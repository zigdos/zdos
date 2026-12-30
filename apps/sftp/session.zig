// The SSH side, in the worker: the host key against KNOWN_HOSTS,
// the login (an Ed25519 or RSA key, else the password) and the sftp
// subsystem on one session channel; questions go to the window
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const net = @import("../zdos/net.zig");
const users = @import("../zdos/users.zig");
const ssh = @import("../ssh/transport.zig");
const wire = @import("../ssh/wire.zig");
const keys = @import("../ssh/keys.zig");
const cores = @import("../ssh/cores.zig");
const worker = @import("../remote/worker.zig");

const Msg = ssh.Msg;
const a = zdos.allocator;

pub const Error = error{ AuthFailed, ChannelRefused, RequestRefused, Canceled, Closed, PacketTooLong } || ssh.Error;

// What the server may send before we take it, and our buffer for it
const window_size: u32 = 512 * 1024;
const packet_max: u32 = 32768;
const in_size = window_size + 64 * 1024;

pub fn errorText(err: anyerror) []const u8 {
    inline for (@typeInfo(zdos.Error).error_set.?) |e| {
        if (err == @field(anyerror, e.name)) return zdos.message(@field(zdos.Error, e.name));
    }
    return switch (err) {
        error.AuthFailed => "Permission denied",
        error.HostKeyRejected => "The host key was not accepted",
        error.BadHostKey => "An unsupported or changed host key",
        error.BadSignature => "The host key's signature is wrong",
        error.NoCommonAlgorithm => "No algorithms in common (the server needs curve25519, ChaCha20 or AES-GCM)",
        error.Disconnected => "Disconnected by the server",
        error.BadMac => "Corrupted data",
        error.ChannelRefused, error.RequestRefused => "The server has no SFTP",
        error.Canceled => "Canceled",
        error.Closed, error.ConnectionAborted => "The connection was closed",
        error.PacketTooLong => "The server sent too much at once",
        else => @errorName(err),
    };
}

// Why the last connection was refused, when more than its error
// says (a changed host key)
pub var why: [400]u8 = undefined;
pub var why_len: usize = 0;

fn setWhy(comptime fmt: []const u8, args: anytype) void {
    why_len = (std.fmt.bufPrint(&why, fmt, args) catch "").len;
}

pub const Target = struct {
    host: []const u8,
    port: u16 = 22,
    user: []const u8,
    key: []const u8 = "", // else %HOME%\.SSH\ID_ED25519
};

pub const Session = struct {
    t: *ssh.Transport,
    sock: net.Socket,
    host: [256]u8 = undefined,
    host_len: usize = 0,
    port: u16 = 22,
    remote: u32 = 0,
    remote_window: u64 = 0,
    remote_max: u32 = 0,
    consumed: u32 = 0,
    closed: bool = false,
    eof: bool = false,
    reply: ?bool = null, // CHANNEL_SUCCESS / FAILURE came
    // the channel's data as it came, not yet taken
    in: []u8 = &.{},
    in_start: usize = 0,
    in_end: usize = 0,
    taken: usize = 0, // given out by packet, dropped at the next

    fn hostName(self: *const Session) []const u8 {
        return self.host[0..self.host_len];
    }

    pub fn deinit(self: *Session) void {
        if (self.in.len > 0) a.free(self.in);
        self.t.destroy();
        self.sock.close();
        a.destroy(self);
    }

    pub fn close(self: *Session) void {
        if (!self.closed) {
            var w = self.t.writer(Msg.channel_close);
            w.int(self.remote) catch {};
            self.t.send(w.slice()) catch {};
            self.closed = true;
        }
        self.t.disconnect(11, "bye");
    }

    // LOGIN

    fn login(self: *Session, target: Target) Error!void {
        var methods_buf: [256]u8 = undefined;
        var methods: []const u8 = "";
        // "none" tells the methods (or lets in):
        {
            var w = self.t.writer(Msg.userauth_request);
            try w.string(target.user);
            try w.string("ssh-connection");
            try w.string("none");
            try self.t.send(w.slice());
            if (try self.authReply(&methods_buf, &methods) == .success) return;
        }
        // the server's key file, else each of the user's in turn (a
        // server may know only one of them):
        var names_buf: [2][320]u8 = undefined;
        var names: [2][]const u8 = undefined;
        var count: usize = 0;
        if (target.key.len > 0) {
            names[0] = target.key;
            count = 1;
        } else {
            var hb: [300]u8 = undefined;
            if (zdos.getVar("HOME", &hb)) |home| {
                for ([_][]const u8{ "ID_ED25519", "ID_RSA" }) |name| {
                    names[count] = std.fmt.bufPrint(&names_buf[count], "{s}\\.SSH\\{s}", .{ home, name }) catch continue;
                    count += 1;
                }
            }
        }
        for (names[0..count]) |path| {
            if (!wire.listHas(methods, "publickey")) break;
            if (try self.loadKey(path, target.key.len > 0)) |key_in| {
                var key = key_in;
                defer key.wipe();
                if (try self.keyLogin(&key, target.user, &methods_buf, &methods)) return;
            }
        }
        var tries: usize = 0;
        while (tries < 3) : (tries += 1) {
            const kbd = wire.listHas(methods, "keyboard-interactive");
            const pass = wire.listHas(methods, "password");
            if (!pass and !kbd) break;
            if (pass) {
                var pw_buf: [128]u8 = undefined;
                defer users.wipe(&pw_buf);
                var pb: [400]u8 = undefined;
                const prompt = std.fmt.bufPrint(&pb, "{s}@{s}'s password:", .{ target.user, self.hostName() }) catch "Password:";
                const pw = worker.askSecret(if (tries == 0) "Password" else "Password (again)", prompt, false, &pw_buf) orelse return error.Canceled;
                var w = self.t.writer(Msg.userauth_request);
                try w.string(target.user);
                try w.string("ssh-connection");
                try w.string("password");
                try w.boolean(false);
                try w.string(pw);
                try self.t.send(w.slice());
            } else {
                var w = self.t.writer(Msg.userauth_request);
                try w.string(target.user);
                try w.string("ssh-connection");
                try w.string("keyboard-interactive");
                try w.string("");
                try w.string("");
                try self.t.send(w.slice());
            }
            if (try self.authReply(&methods_buf, &methods) == .success) return;
        }
        return error.AuthFailed;
    }

    const Reply = enum { success, failure };

    // Until SUCCESS or FAILURE (the methods left into methods);
    // banners shown, keyboard-interactive prompts answered
    fn authReply(self: *Session, buf: *[256]u8, methods: *[]const u8) Error!Reply {
        while (true) {
            const p = try self.t.receive();
            var r = wire.Reader.init(p[1..]);
            switch (p[0]) {
                Msg.userauth_success => return .success,
                Msg.userauth_failure => {
                    const list = try r.string();
                    const n = @min(list.len, buf.len);
                    @memcpy(buf[0..n], list[0..n]);
                    methods.* = buf[0..n];
                    return .failure;
                },
                Msg.userauth_banner => worker.banner(try r.string()),
                Msg.userauth_pk_ok => try self.answerPrompts(&r),
                else => {},
            }
        }
    }

    // RFC 4256: each prompt asked in a dialog
    fn answerPrompts(self: *Session, r: *wire.Reader) Error!void {
        const name = try r.string();
        const instruction = try r.string();
        _ = try r.string();
        const count = try r.int();
        var answers: [4][128]u8 = undefined;
        var lens: [4]usize = .{ 0, 0, 0, 0 };
        defer users.wipe(std.mem.asBytes(&answers));
        var i: u32 = 0;
        while (i < count) : (i += 1) {
            const prompt = try r.string();
            const echo = try r.boolean();
            if (i >= answers.len) continue;
            var tb: [600]u8 = undefined;
            const text = std.fmt.bufPrint(&tb, "{s}{s}{s}", .{ instruction, if (instruction.len > 0) "\n" else "", prompt }) catch prompt;
            const got = worker.askSecret(if (name.len > 0) name else "Login", text, echo, &answers[i]) orelse return error.Canceled;
            lens[i] = got.len;
        }
        var w = self.t.writer(Msg.userauth_info_response);
        try w.int(count);
        i = 0;
        while (i < count) : (i += 1) try w.string(if (i < answers.len) answers[i][0..lens[i]] else "");
        try self.t.send(w.slice());
    }

    // The server's key file, else the user's; a passphrase asked
    // A key file read (its passphrase asked); null: none there, or
    // not usable (said why); own: the server's own, said if missing
    fn loadKey(self: *Session, path: []const u8, own: bool) Error!?keys.Key {
        _ = self;
        return keys.loadPrivate(path, null) catch |err| switch (err) {
            error.NeedPassphrase => {
                var tries: usize = 0;
                while (tries < 3) : (tries += 1) {
                    var pw_buf: [128]u8 = undefined;
                    defer users.wipe(&pw_buf);
                    var pb: [400]u8 = undefined;
                    const prompt = std.fmt.bufPrint(&pb, "Passphrase for the key {s}:", .{path}) catch "Passphrase:";
                    const pw = worker.askSecret(if (tries == 0) "Passphrase" else "Passphrase (again)", prompt, false, &pw_buf) orelse return error.Canceled;
                    return keys.loadPrivate(path, pw) catch |e| switch (e) {
                        error.WrongPassphrase => continue,
                        else => {
                            worker.notice("{s}: {s}", .{ path, keys.why(e) });
                            return null;
                        },
                    };
                }
                return null;
            },
            error.NotFound, error.PathNotFound => {
                if (own) worker.notice("{s}: no such key file", .{path});
                return null;
            },
            // a key there but not usable: said why (else only "denied")
            else => {
                worker.notice("{s}: {s}", .{ path, keys.why(err) });
                return null;
            },
        };
    }

    // The signing on another core (RSA's takes a moment)
    const SignJob = struct {
        key: *const keys.Key,
        session_id: []const u8,
        user: []const u8,
        data: [2048]u8 = undefined,
        sig: [keys.rsa_bytes + 64]u8 = undefined,
        login: ?keys.Login = null,

        fn work(j: *SignJob) void {
            j.login = keys.loginRequest(j.key, j.session_id, j.user, &j.data, &j.sig) catch null;
        }
    };

    fn keyLogin(self: *Session, key: *const keys.Key, user: []const u8, buf: *[256]u8, methods: *[]const u8) Error!bool {
        var job: SignJob = .{ .key = key, .session_id = &self.t.session_id, .user = user };
        cores.run(SignJob, &job, SignJob.work, false);
        const signed = job.login orelse return false;
        var w = self.t.writer(Msg.userauth_request);
        try w.bytes(signed.request);
        try w.string(signed.sig);
        try self.t.send(w.slice());
        return try self.authReply(buf, methods) == .success;
    }

    // THE CHANNEL

    fn openChannel(self: *Session) Error!void {
        var w = self.t.writer(Msg.channel_open);
        try w.string("session");
        try w.int(0);
        try w.int(window_size);
        try w.int(packet_max);
        try self.t.send(w.slice());
        while (true) {
            const p = try self.t.receive();
            var r = wire.Reader.init(p[1..]);
            switch (p[0]) {
                Msg.channel_open_confirmation => {
                    _ = try r.int();
                    self.remote = try r.int();
                    self.remote_window = try r.int();
                    self.remote_max = @max(try r.int(), 512);
                    return;
                },
                Msg.channel_open_failure => return error.ChannelRefused,
                Msg.global_request => try self.globalRequest(&r),
                else => {},
            }
        }
    }

    fn subsystem(self: *Session) Error!void {
        var w = self.t.writer(Msg.channel_request);
        try w.int(self.remote);
        try w.string("subsystem");
        try w.boolean(true);
        try w.string("sftp");
        try self.t.send(w.slice());
        while (self.reply == null) {
            try self.pump();
            if (self.closed) return error.RequestRefused;
        }
        defer self.reply = null;
        if (!self.reply.?) return error.RequestRefused;
    }

    fn globalRequest(self: *Session, r: *wire.Reader) Error!void {
        _ = try r.string();
        if (try r.boolean()) try self.t.send(&[1]u8{Msg.request_failure});
    }

    // One message from the server; the channel's data kept in self.in
    fn pump(self: *Session) Error!void {
        const p = try self.t.receive();
        var r = wire.Reader.init(p[1..]);
        switch (p[0]) {
            Msg.channel_data => {
                _ = try r.int();
                try self.keep(try r.string());
            },
            // the server's stderr, not SFTP's:
            Msg.channel_extended_data => {},
            Msg.channel_window_adjust => {
                _ = try r.int();
                self.remote_window +|= try r.int();
            },
            Msg.channel_eof => self.eof = true,
            Msg.channel_close => {
                if (!self.closed) {
                    var w = self.t.writer(Msg.channel_close);
                    try w.int(self.remote);
                    try self.t.send(w.slice());
                }
                self.closed = true;
            },
            Msg.channel_request => {
                _ = try r.int();
                _ = try r.string();
                if (try r.boolean()) {
                    var w = self.t.writer(Msg.channel_failure);
                    try w.int(self.remote);
                    try self.t.send(w.slice());
                }
            },
            Msg.channel_success => self.reply = true,
            Msg.channel_failure => self.reply = false,
            Msg.global_request => try self.globalRequest(&r),
            else => {},
        }
    }

    fn keep(self: *Session, d: []const u8) Error!void {
        if (self.in.len - self.in_end < d.len) {
            const n = self.in_end - self.in_start;
            std.mem.copyForwards(u8, self.in[0..n], self.in[self.in_start..self.in_end]);
            self.in_start = 0;
            self.in_end = n;
            if (self.in.len - self.in_end < d.len) return error.PacketTooLong;
        }
        @memcpy(self.in[self.in_end..][0..d.len], d);
        self.in_end += d.len;
    }

    // The window opened again for what was taken
    fn used(self: *Session, n: usize) Error!void {
        self.consumed += @intCast(n);
        if (self.consumed < window_size / 2 or self.closed) return;
        var w = self.t.writer(Msg.channel_window_adjust);
        try w.int(self.remote);
        try w.int(self.consumed);
        try self.t.send(w.slice());
        self.consumed = 0;
    }

    pub fn write(self: *Session, data: []const u8) Error!void {
        var rest = data;
        while (rest.len > 0) {
            if (self.closed or self.eof) return error.Closed;
            if (self.remote_window == 0) {
                try self.pump();
                continue;
            }
            const n: usize = @intCast(@min(rest.len, self.remote_window, self.remote_max, packet_max - 64));
            var w = self.t.writer(Msg.channel_data);
            try w.int(self.remote);
            try w.string(rest[0..n]);
            try self.t.send(w.slice());
            self.remote_window -= n;
            rest = rest[n..];
        }
    }

    // The next SFTP packet (its length dropped), waited for; valid
    // until the next call
    pub fn packet(self: *Session) Error![]const u8 {
        if (self.taken > 0) {
            self.in_start += self.taken;
            try self.used(self.taken);
            self.taken = 0;
        }
        while (true) {
            const have = self.in_end - self.in_start;
            if (have >= 4) {
                const len = std.mem.readInt(u32, self.in[self.in_start..][0..4], .big);
                if (len > self.in.len - 4) return error.PacketTooLong;
                if (have >= 4 + len) {
                    self.taken = 4 + len;
                    return self.in[self.in_start + 4 ..][0..len];
                }
            }
            if (self.closed or self.eof) return error.Closed;
            try self.pump();
        }
    }
};

// Connected, logged in, sftp started
pub fn open(target: Target) Error!*Session {
    const sock = try net.Socket.connectTo(target.host, target.port);
    errdefer sock.close();
    sock.setOption(net.SocketOption.no_delay, 1) catch {};
    sock.setOption(net.SocketOption.keepalive, 1) catch {};
    sock.setOption(net.SocketOption.recv_timeout, 60_000) catch {};
    const s = try a.create(Session);
    errdefer a.destroy(s);
    s.* = .{ .t = try ssh.Transport.create(sock, .client), .sock = sock, .port = target.port };
    errdefer s.t.destroy();
    s.host_len = @min(target.host.len, s.host.len);
    @memcpy(s.host[0..s.host_len], target.host[0..s.host_len]);
    s.in = try a.alloc(u8, in_size);
    errdefer a.free(s.in);
    s.t.check_host = &checkHost;
    s.t.check_ctx = s;
    try s.t.handshake();
    var w = s.t.writer(Msg.service_request);
    try w.string("ssh-userauth");
    try s.t.send(w.slice());
    const p = try s.t.receive();
    if (p[0] != Msg.service_accept) return error.Protocol;
    try s.login(target);
    try s.openChannel();
    try s.subsystem();
    return s;
}

// Against KNOWN_HOSTS: a new key shown and, if accepted, added; a
// changed one refused
fn checkHost(ctx: ?*anyopaque, blob: []const u8) bool {
    const s: *Session = @ptrCast(@alignCast(ctx.?));
    var name_buf: [300]u8 = undefined;
    const name = if (s.port == 22) s.hostName() else std.fmt.bufPrint(&name_buf, "[{s}]:{d}", .{ s.hostName(), s.port }) catch return false;
    var hb: [300]u8 = undefined;
    const home = zdos.getVar("HOME", &hb) orelse "C:\\USERS\\ROOT";
    var dir_buf: [320]u8 = undefined;
    const dir = std.fmt.bufPrint(&dir_buf, "{s}\\.SSH", .{home}) catch return false;
    var path_buf: [340]u8 = undefined;
    const path = std.fmt.bufPrint(&path_buf, "{s}\\KNOWN_HOSTS", .{dir}) catch return false;
    var fp: [64]u8 = undefined;
    switch (keys.checkKnownHost(path, name, blob)) {
        .known => return true,
        .changed => {
            setWhy("The host key of {s} has changed (now {s}). Someone may be listening in. The old key is in {s}.", .{ name, keys.fingerprint(blob, &fp), path });
            return false;
        },
        .unknown => {},
    }
    var kr = wire.Reader.init(blob);
    var tb: [600]u8 = undefined;
    const text = std.fmt.bufPrint(&tb, "The authenticity of {s} can't be established.\n{s} key fingerprint:\n{s}\nConnect and remember this key?", .{ name, kr.string() catch "?", keys.fingerprint(blob, &fp) }) catch return false;
    if (!worker.askYes("Unknown host", text, "Connect")) return false;
    zdos.makeDir(dir) catch {};
    keys.addKnownHost(path, name, blob) catch |err| worker.notice("{s}: {s}", .{ path, zdos.message(err) });
    return true;
}
