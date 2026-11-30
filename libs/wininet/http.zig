// HTTP REQUESTS: HTTP/1.1 on a socket, TLS for https; one connection
// per request ("Connection: close"); bodies by Content-Length,
// chunked or to the end; redirects followed; no compression
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../wininet.zig");
const url = @import("url.zig");
const w = zdos.win32;
const cc = w.cc;
const BOOL = w.BOOL;
const DWORD = w.DWORD;
const CA = ?[*:0]const u8;
const CW = ?[*:0]const u16;
const SYSTEMTIME = zdos.kernel_api.SYSTEMTIME;
const Socket = zdos.net.Socket;
const Tls = zdos.zcrypt.Tls;
const Obj = core.Obj;
const fail = core.fail;
const failNull = core.failNull;
const a = zdos.allocator;
const List = std.ArrayListUnmanaged(u8);

// INTERNET_FLAG_*, SECURITY_FLAG_*
const FLAG_SECURE: u32 = 0x00800000;
const FLAG_NO_AUTO_REDIRECT: u32 = 0x00200000;
const FLAG_NO_COOKIES: u32 = 0x00080000;
const FLAG_IGNORE_CERT_CN_INVALID: u32 = 0x00001000;
const FLAG_IGNORE_CERT_DATE_INVALID: u32 = 0x00002000;
const SECURITY_FLAG_IGNORE_UNKNOWN_CA: u32 = 0x00000100;

const max_redirects = 10;

pub const Body = enum { none, length, chunked, to_close, file, done };

pub const Request = struct {
    obj: *Obj,
    verb: []u8,
    path: []u8,
    version: []u8,
    host: []u8,
    port: u16,
    secure: bool,
    // the program's headers, "Name: value\r\n" each
    headers: List = .empty,
    sock: ?Socket = null,
    tls: ?Tls = null,
    file: ?zdos.File = null,
    // the response: status line's parts, headers ("Name: value\r\n" each)
    sent: bool = false,
    status: u32 = 0,
    status_text: List = .empty,
    resp_version: List = .empty,
    resp_headers: List = .empty,
    // the request line and headers sent (HTTP_QUERY_FLAG_REQUEST_HEADERS)
    req_headers: List = .empty,
    body: Body = .none,
    left: u64 = 0,
    rx: [8192]u8 = undefined,
    rx_from: usize = 0,
    rx_to: usize = 0,
    // HttpSendRequestEx's body being written
    streaming: bool = false,
};

pub fn free(r: *Request) void {
    disconnect(r);
    a.free(r.verb);
    a.free(r.path);
    a.free(r.version);
    a.free(r.host);
    inline for (.{ "headers", "status_text", "resp_version", "resp_headers", "req_headers" }) |f| @field(r, f).deinit(a);
    a.destroy(r);
}

fn disconnect(r: *Request) void {
    if (r.tls) |t| t.deinit();
    r.tls = null;
    if (r.sock) |s| s.close();
    r.sock = null;
    if (r.file) |f| f.close();
    r.file = null;
}

pub fn applyTimeouts(o: *Obj, r: *Request) void {
    const s = r.sock orelse return;
    s.setOption(zdos.net.SocketOption.recv_timeout, o.recv_timeout) catch {};
    s.setOption(zdos.net.SocketOption.send_timeout, o.send_timeout) catch {};
}

pub fn urlOf(r: *Request, buf: []u8) []const u8 {
    const scheme = if (r.secure) "https" else "http";
    const def: u16 = if (r.secure) 443 else 80;
    if (r.port == def) return std.fmt.bufPrint(buf, "{s}://{s}{s}", .{ scheme, r.host, r.path }) catch "";
    return std.fmt.bufPrint(buf, "{s}://{s}:{d}{s}", .{ scheme, r.host, r.port, r.path }) catch "";
}

fn requestOf(h: ?*anyopaque) ?*Request {
    const o = core.objOf(h) orelse {
        core.setError(core.ERROR_INVALID_HANDLE);
        return null;
    };
    return o.req orelse {
        core.setError(core.ERROR_INTERNET_INCORRECT_HANDLE_TYPE);
        return null;
    };
}

// OPENING A REQUEST

fn openRequest(h: ?*anyopaque, verb: []const u8, object: []const u8, version: []const u8, referrer: []const u8, accept: []const []const u8, flags: u32, context: usize) ?*anyopaque {
    const c = core.objOf(h) orelse return failNull(core.ERROR_INVALID_HANDLE);
    if (c.kind != .http) return failNull(core.ERROR_INTERNET_INCORRECT_HANDLE_TYPE);
    const o = core.newObj(.request, c, context) orelse return failNull(core.ERROR_NOT_ENOUGH_MEMORY);
    o.flags = flags | c.flags;
    const secure = o.flags & FLAG_SECURE != 0;
    const r = a.create(Request) catch {
        _ = core.InternetCloseHandle(o);
        return failNull(core.ERROR_NOT_ENOUGH_MEMORY);
    };
    r.* = .{
        .obj = o,
        .verb = core.dupe(if (verb.len > 0) verb else "GET"),
        .path = core.dupe(if (object.len == 0) "/" else object),
        .version = core.dupe(if (version.len > 0) version else "HTTP/1.1"),
        .host = core.dupe(c.host),
        .port = if (c.port != 0) c.port else if (secure) 443 else 80,
        .secure = secure,
    };
    if (r.path.len > 0 and r.path[0] != '/' and std.mem.indexOf(u8, r.path, "://") == null) {
        const p = std.mem.concat(a, u8, &.{ "/", r.path }) catch r.path;
        if (p.ptr != r.path.ptr) a.free(r.path);
        r.path = p;
    }
    o.req = r;
    if (accept.len > 0) {
        const wr = r.headers.writer(a);
        wr.writeAll("Accept: ") catch {};
        for (accept, 0..) |t, i| wr.print("{s}{s}", .{ if (i > 0) ", " else "", t }) catch {};
        wr.writeAll("\r\n") catch {};
    }
    if (referrer.len > 0) r.headers.writer(a).print("Referer: {s}\r\n", .{referrer}) catch {};
    core.completed(o, @intFromPtr(o), 0);
    return o;
}

fn acceptList(comptime T: type, types: ?[*]const ?[*:0]const T, buf: *[16][]const u8, store: *[16]?[]u8) []const []const u8 {
    const t = types orelse return &.{};
    var n: usize = 0;
    while (n < 16) : (n += 1) {
        const s = t[n] orelse break;
        if (T == u8) {
            buf[n] = std.mem.span(s);
        } else {
            store[n] = url.utf8(s);
            buf[n] = store[n] orelse "";
        }
    }
    return buf[0..n];
}

pub fn HttpOpenRequestA(h: ?*anyopaque, verb: CA, object: CA, version: CA, referrer: CA, accept: ?[*]const ?[*:0]const u8, flags: DWORD, context: usize) callconv(cc) ?*anyopaque {
    var b: [16][]const u8 = undefined;
    var st: [16]?[]u8 = @splat(null);
    const at = acceptList(u8, accept, &b, &st);
    return openRequest(h, url.spanA(verb) orelse "", url.spanA(object) orelse "", url.spanA(version) orelse "", url.spanA(referrer) orelse "", at, flags, context);
}

pub fn HttpOpenRequestW(h: ?*anyopaque, verb: CW, object: CW, version: CW, referrer: CW, accept: ?[*]const ?[*:0]const u16, flags: DWORD, context: usize) callconv(cc) ?*anyopaque {
    var b: [16][]const u8 = undefined;
    var st: [16]?[]u8 = @splat(null);
    const at = acceptList(u16, accept, &b, &st);
    defer for (st) |s| if (s) |x| a.free(x);
    const strs = [_]CW{ verb, object, version, referrer };
    var u: [4]?[]u8 = undefined;
    for (strs, 0..) |s, i| u[i] = url.utf8(s);
    defer for (u) |s| if (s) |x| a.free(x);
    return openRequest(h, u[0] orelse "", u[1] orelse "", u[2] orelse "", u[3] orelse "", at, flags, context);
}

// HEADERS THE PROGRAM ADDS

const ADDREQ_FLAG_ADD_IF_NEW: u32 = 0x10000000;
const ADDREQ_FLAG_ADD: u32 = 0x20000000;
const ADDREQ_FLAG_COALESCE_WITH_COMMA: u32 = 0x40000000;
const ADDREQ_FLAG_COALESCE_WITH_SEMICOLON: u32 = 0x01000000;
const ADDREQ_FLAG_REPLACE: u32 = 0x80000000;

// A header's line in a "Name: value\r\n" list: its range
fn findHeader(list: []const u8, name: []const u8, index: usize) ?[2]usize {
    var at: usize = 0;
    var k: usize = 0;
    while (at < list.len) {
        const end = if (std.mem.indexOfPos(u8, list, at, "\r\n")) |e| e + 2 else list.len;
        const line = list[at..end];
        if (std.mem.indexOfScalar(u8, line, ':')) |c| {
            if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, line[0..c], " \t"), name)) {
                if (k == index) return .{ at, end };
                k += 1;
            }
        }
        at = end;
    }
    return null;
}

fn headerValue(list: []const u8, name: []const u8, index: usize) ?[]const u8 {
    const r = findHeader(list, name, index) orelse return null;
    const line = list[r[0]..r[1]];
    const c = std.mem.indexOfScalar(u8, line, ':').?;
    return std.mem.trim(u8, line[c + 1 ..], " \t\r\n");
}

fn addHeaders(r: *Request, text: []const u8, mods: u32) bool {
    var it = std.mem.tokenizeAny(u8, text, "\r\n");
    while (it.next()) |line_raw| {
        const line = std.mem.trim(u8, line_raw, " \t");
        const c = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        const name = std.mem.trim(u8, line[0..c], " \t");
        const value = std.mem.trim(u8, line[c + 1 ..], " \t");
        if (name.len == 0) continue;
        const had = findHeader(r.headers.items, name, 0);
        if (mods & ADDREQ_FLAG_ADD_IF_NEW != 0 and had != null) {
            core.setError(core.ERROR_HTTP_HEADER_ALREADY_EXISTS);
            return false;
        }
        if (had) |range| {
            if (mods & (ADDREQ_FLAG_COALESCE_WITH_COMMA | ADDREQ_FLAG_COALESCE_WITH_SEMICOLON) != 0) {
                const sep: []const u8 = if (mods & ADDREQ_FLAG_COALESCE_WITH_SEMICOLON != 0) "; " else ", ";
                const ins = std.mem.concat(a, u8, &.{ sep, value }) catch return false;
                defer a.free(ins);
                r.headers.insertSlice(a, range[1] - 2, ins) catch return false;
                continue;
            }
            if (mods & ADDREQ_FLAG_REPLACE != 0) {
                r.headers.replaceRange(a, range[0], range[1] - range[0], "") catch return false;
                if (value.len == 0) continue;
            }
        } else if (mods & ADDREQ_FLAG_REPLACE != 0 and mods & ADDREQ_FLAG_ADD == 0 and value.len == 0) continue;
        r.headers.writer(a).print("{s}: {s}\r\n", .{ name, value }) catch return false;
    }
    return true;
}

fn headerText(comptime T: type, p: ?[*]const T, len: u32) ?[]u8 {
    const s = p orelse return a.alloc(u8, 0) catch null;
    var n: usize = len;
    if (len == std.math.maxInt(u32)) {
        n = 0;
        while (s[n] != 0) n += 1;
    }
    if (T == u8) return a.dupe(u8, s[0..n]) catch null;
    const buf = a.alloc(u8, n * 3 + 1) catch return null;
    defer a.free(buf);
    return a.dupe(u8, w.fromWide(s, @intCast(n), buf)) catch null;
}

fn addRequestHeaders(comptime T: type, h: ?*anyopaque, p: ?[*]const T, len: u32, mods: u32) BOOL {
    const r = requestOf(h) orelse return 0;
    const t = headerText(T, p, len) orelse return fail(core.ERROR_NOT_ENOUGH_MEMORY);
    defer a.free(t);
    return @intFromBool(addHeaders(r, t, mods));
}

pub fn HttpAddRequestHeadersA(h: ?*anyopaque, p: ?[*]const u8, len: DWORD, mods: DWORD) callconv(cc) BOOL {
    return addRequestHeaders(u8, h, p, len, mods);
}

pub fn HttpAddRequestHeadersW(h: ?*anyopaque, p: ?[*]const u16, len: DWORD, mods: DWORD) callconv(cc) BOOL {
    return addRequestHeaders(u16, h, p, len, mods);
}

// CONNECTING, SENDING

fn netError(e: anyerror) u32 {
    return switch (e) {
        error.HostNotFound, error.NotFound => core.ERROR_INTERNET_NAME_NOT_RESOLVED,
        error.TimedOut, error.WouldBlock => core.ERROR_INTERNET_TIMEOUT,
        error.ConnectionRefused, error.HostUnreachable, error.NetworkDown => core.ERROR_INTERNET_CANNOT_CONNECT,
        error.ConnectionReset, error.BrokenPipe => core.ERROR_INTERNET_CONNECTION_RESET,
        error.OutOfMemory => core.ERROR_NOT_ENOUGH_MEMORY,
        error.TlsCertificateNotVerified, error.NoCertificates => core.ERROR_INTERNET_INVALID_CA,
        error.CertificateHostMismatch => core.ERROR_INTERNET_SEC_CERT_CN_INVALID,
        error.CertificateExpired, error.CertificateNotYetValid => core.ERROR_INTERNET_SEC_CERT_DATE_INVALID,
        error.TlsFailed => core.ERROR_INTERNET_SECURITY_CHANNEL_ERROR,
        else => core.ERROR_INTERNET_CONNECTION_ABORTED,
    };
}

fn unixTime() i64 {
    const t = zdos.getTime();
    const y: i64 = if (t.month <= 2) @as(i64, t.year) - 1 else t.year;
    const m: i64 = t.month;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const doy = @divFloor(153 * (if (m > 2) m - 3 else m + 9) + 2, 5) + t.day - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    const days = era * 146097 + doe - 719468;
    return days * 86400 + @as(i64, t.hour) * 3600 + @as(i64, t.minute) * 60 + t.second;
}

// A certificate's fault the program said to ignore
fn ignored(o: *Obj, e: anyerror) bool {
    const f = o.flags | o.security;
    return switch (e) {
        error.TlsCertificateNotVerified, error.NoCertificates => f & SECURITY_FLAG_IGNORE_UNKNOWN_CA != 0,
        error.CertificateHostMismatch => f & FLAG_IGNORE_CERT_CN_INVALID != 0,
        error.CertificateExpired, error.CertificateNotYetValid => f & FLAG_IGNORE_CERT_DATE_INVALID != 0,
        else => false,
    };
}

fn dial(r: *Request) !void {
    const o = r.obj;
    core.notify(o, core.STATUS_CONNECTING_TO_SERVER, r.host.ptr, @intCast(r.host.len));
    var s = try Socket.connectTo(r.host, r.port);
    if (r.secure) {
        if (Tls.connect(s, r.host, true, unixTime())) |t| {
            r.tls = t;
        } else |e| {
            s.close();
            if (!ignored(o, e)) return e;
            // the fault ignored: again, unchecked:
            s = try Socket.connectTo(r.host, r.port);
            r.tls = Tls.connect(s, r.host, false, unixTime()) catch |e2| {
                s.close();
                return e2;
            };
        }
    }
    r.sock = s;
    applyTimeouts(o, r);
    core.notify(o, core.STATUS_CONNECTED_TO_SERVER, r.host.ptr, @intCast(r.host.len));
}

fn send(r: *Request, data: []const u8) !void {
    if (r.tls) |t| return t.writeAll(data);
    return (r.sock orelse return error.NotConnected).sendAll(data);
}

fn recv(r: *Request, out: []u8) !usize {
    if (r.tls) |t| return t.read(out);
    return (r.sock orelse return 0).recv(out);
}

// Request line and headers; length: the body's (null: none told)
fn sendHead(r: *Request, extra: []const u8, length: ?u64) !void {
    const o = r.obj;
    r.req_headers.clearRetainingCapacity();
    const wr = r.req_headers.writer(a);
    try wr.print("{s} {s} {s}\r\n", .{ r.verb, r.path, r.version });
    const def: u16 = if (r.secure) 443 else 80;
    const hs = r.headers.items;
    if (findHeader(hs, "Host", 0) == null and findHeader(extra, "Host", 0) == null) {
        if (r.port == def) try wr.print("Host: {s}\r\n", .{r.host}) else try wr.print("Host: {s}:{d}\r\n", .{ r.host, r.port });
    }
    const agent = core.agentOf(o);
    if (agent.len > 0 and findHeader(hs, "User-Agent", 0) == null) try wr.print("User-Agent: {s}\r\n", .{agent});
    try wr.writeAll(hs);
    if (extra.len > 0) {
        try wr.writeAll(std.mem.trimRight(u8, extra, "\r\n"));
        try wr.writeAll("\r\n");
    }
    if (o.flags & FLAG_NO_COOKIES == 0 and findHeader(hs, "Cookie", 0) == null) {
        var ck: List = .empty;
        defer ck.deinit(a);
        core.cookiesFor(r.host, r.path, null, &ck);
        if (ck.items.len > 0) try wr.print("Cookie: {s}\r\n", .{ck.items});
    }
    if (length) |n| {
        if (findHeader(hs, "Content-Length", 0) == null) try wr.print("Content-Length: {d}\r\n", .{n});
    }
    if (findHeader(hs, "Connection", 0) == null) try wr.writeAll("Connection: close\r\n");
    try wr.writeAll("\r\n");
    core.notify(o, core.STATUS_SENDING_REQUEST, null, 0);
    try send(r, r.req_headers.items);
}

fn resetResponse(r: *Request) void {
    disconnect(r);
    r.sent = false;
    r.status = 0;
    r.status_text.clearRetainingCapacity();
    r.resp_version.clearRetainingCapacity();
    r.resp_headers.clearRetainingCapacity();
    r.body = .none;
    r.left = 0;
    r.rx_from = 0;
    r.rx_to = 0;
    r.streaming = false;
}

// RECEIVING: lines and bytes through rx

fn fill(r: *Request) !bool {
    if (r.rx_from == r.rx_to) {
        r.rx_from = 0;
        r.rx_to = 0;
    } else if (r.rx_to == r.rx.len) {
        std.mem.copyForwards(u8, &r.rx, r.rx[r.rx_from..r.rx_to]);
        r.rx_to -= r.rx_from;
        r.rx_from = 0;
        if (r.rx_to == r.rx.len) return error.HeaderTooLong;
    }
    const n = try recv(r, r.rx[r.rx_to..]);
    r.rx_to += n;
    return n > 0;
}

// The next line, without its CRLF (valid until the next fill)
fn readLine(r: *Request) ![]const u8 {
    while (true) {
        if (std.mem.indexOfScalar(u8, r.rx[r.rx_from..r.rx_to], '\n')) |k| {
            const l = r.rx[r.rx_from .. r.rx_from + k];
            r.rx_from += k + 1;
            return std.mem.trimRight(u8, l, "\r");
        }
        if (!try fill(r)) return error.ConnectionAborted;
    }
}

fn receiveHead(r: *Request) !void {
    const o = r.obj;
    core.notify(o, core.STATUS_RECEIVING_RESPONSE, null, 0);
    while (true) {
        r.resp_headers.clearRetainingCapacity();
        r.status_text.clearRetainingCapacity();
        r.resp_version.clearRetainingCapacity();
        const status_line = try readLine(r);
        if (!std.mem.startsWith(u8, status_line, "HTTP/")) return error.InvalidResponse;
        var parts = std.mem.splitScalar(u8, status_line, ' ');
        try r.resp_version.appendSlice(a, parts.next().?);
        r.status = std.fmt.parseInt(u32, parts.next() orelse return error.InvalidResponse, 10) catch return error.InvalidResponse;
        try r.status_text.appendSlice(a, parts.rest());
        while (true) {
            const l = try readLine(r);
            if (l.len == 0) break;
            try r.resp_headers.appendSlice(a, l);
            try r.resp_headers.appendSlice(a, "\r\n");
        }
        // 100 Continue and the like: the next head:
        if (r.status >= 200 or r.status < 100) break;
    }
    core.notify(o, core.STATUS_RESPONSE_RECEIVED, null, 0);
    const hs = r.resp_headers.items;
    // cookies:
    if (o.flags & FLAG_NO_COOKIES == 0) {
        var i: usize = 0;
        const dir = if (std.mem.lastIndexOfScalar(u8, pathOnly(r.path), '/')) |k| r.path[0..@max(k, 1)] else "/";
        while (headerValue(hs, "Set-Cookie", i)) |v| : (i += 1) _ = core.storeCookie(r.host, dir, null, v);
    }
    const te = headerValue(hs, "Transfer-Encoding", 0);
    if (std.ascii.eqlIgnoreCase(r.verb, "HEAD") or r.status == 204 or r.status == 304) {
        r.body = .none;
    } else if (te != null and std.ascii.indexOfIgnoreCase(te.?, "chunked") != null) {
        r.body = .chunked;
        r.left = 0;
    } else if (headerValue(hs, "Content-Length", 0)) |cl| {
        r.left = std.fmt.parseInt(u64, cl, 10) catch return error.InvalidResponse;
        r.body = .length;
    } else r.body = .to_close;
    if (r.body == .none or (r.body == .length and r.left == 0)) finish(r);
    r.sent = true;
}

fn pathOnly(p: []const u8) []const u8 {
    return p[0 .. std.mem.indexOfAny(u8, p, "?#") orelse p.len];
}

fn finish(r: *Request) void {
    r.body = .done;
    disconnect(r);
}

// Up to out.len of the body's bytes; 0: its end
fn readBody(r: *Request, out: []u8) !usize {
    while (true) switch (r.body) {
        .none, .done => return 0,
        .file => {
            const n = try r.file.?.read(out);
            if (n == 0) finish(r);
            return n;
        },
        .chunked => if (r.left == 0) {
            const l = try readLine(r);
            const hex = std.mem.trim(u8, l[0 .. std.mem.indexOfScalar(u8, l, ';') orelse l.len], " \t");
            if (hex.len == 0) continue;
            r.left = std.fmt.parseInt(u64, hex, 16) catch return error.InvalidResponse;
            if (r.left == 0) {
                // the trailer, to its empty line:
                while ((try readLine(r)).len != 0) {}
                finish(r);
                return 0;
            }
        } else {
            const n = try take(r, out[0..@min(out.len, r.left)]);
            if (n == 0) return error.ConnectionAborted;
            r.left -= n;
            // the chunk's CRLF:
            if (r.left == 0) _ = try readLine(r);
            return n;
        },
        .length => {
            const n = try take(r, out[0..@min(out.len, r.left)]);
            if (n == 0) return error.ConnectionAborted;
            r.left -= n;
            if (r.left == 0) finish(r);
            return n;
        },
        .to_close => {
            const n = try take(r, out);
            if (n == 0) finish(r);
            return n;
        },
    };
}

fn take(r: *Request, out: []u8) !usize {
    if (out.len == 0) return 0;
    if (r.rx_from == r.rx_to and !try fill(r)) return 0;
    const n = @min(out.len, r.rx_to - r.rx_from);
    @memcpy(out[0..n], r.rx[r.rx_from .. r.rx_from + n]);
    r.rx_from += n;
    return n;
}

// The rest of a body nobody wants (before a redirect)
fn drain(r: *Request) void {
    var b: [1024]u8 = undefined;
    var guard: usize = 0;
    while (guard < 1024) : (guard += 1) {
        const n = readBody(r, &b) catch break;
        if (n == 0) break;
    }
    disconnect(r);
}

// REDIRECTS: a 3xx with a Location, to the new place (the method
// GET for 301, 302, 303 after a POST); body: what to send again
fn redirect(r: *Request, can_resend: bool) !bool {
    if (r.obj.flags & FLAG_NO_AUTO_REDIRECT != 0) return false;
    if (r.status < 300 or r.status > 308 or r.status == 304 or r.status == 305 or r.status == 306) return false;
    const loc = headerValue(r.resp_headers.items, "Location", 0) orelse return false;
    var cur_b: [2048]u8 = undefined;
    const cur = urlOf(r, &cur_b);
    var next: List = .empty;
    defer next.deinit(a);
    try url.combine(cur, loc, &next);
    const p = url.split(u8, next.items) orelse return false;
    if (p.number != 3 and p.number != 4) return false;
    const to_get = r.status != 307 and r.status != 308;
    if (!to_get and !can_resend) return false;
    core.notify(r.obj, core.STATUS_REDIRECT, next.items.ptr, @intCast(next.items.len));
    const host = next.items[p.host[0]..p.host[1]];
    const path = next.items[p.path[0]..p.extra[1]];
    const new_host = try a.dupe(u8, host);
    const new_path = try a.dupe(u8, if (path.len == 0) "/" else path);
    drain(r);
    a.free(r.host);
    a.free(r.path);
    r.host = new_host;
    r.path = new_path;
    r.secure = p.number == 4;
    r.port = if (p.port != 0) p.port else if (r.secure) 443 else 80;
    if (to_get and !std.ascii.eqlIgnoreCase(r.verb, "HEAD") and !std.ascii.eqlIgnoreCase(r.verb, "GET")) {
        a.free(r.verb);
        r.verb = try a.dupe(u8, "GET");
        while (findHeader(r.headers.items, "Content-Type", 0)) |range| r.headers.replaceRange(a, range[0], range[1] - range[0], "") catch break;
    }
    return true;
}

// The whole exchange: connect, head, body, response; redirects
fn exchange(r: *Request, extra: []const u8, body: []const u8) !void {
    var hops: usize = 0;
    var data = body;
    while (true) : (hops += 1) {
        resetResponse(r);
        try dial(r);
        const has_body = data.len > 0 or std.ascii.eqlIgnoreCase(r.verb, "POST") or std.ascii.eqlIgnoreCase(r.verb, "PUT");
        try sendHead(r, extra, if (has_body) data.len else null);
        if (data.len > 0) try send(r, data);
        var n: DWORD = @intCast(r.req_headers.items.len + data.len);
        core.notify(r.obj, core.STATUS_REQUEST_SENT, &n, 4);
        try receiveHead(r);
        if (hops >= max_redirects) return;
        const verb_was_get = std.ascii.eqlIgnoreCase(r.verb, "GET") or std.ascii.eqlIgnoreCase(r.verb, "HEAD");
        if (!try redirect(r, true)) return;
        if (std.ascii.eqlIgnoreCase(r.verb, "GET") and !verb_was_get) data = "";
    }
}

fn sendRequest(r: *Request, extra: []const u8, body: []const u8) BOOL {
    exchange(r, extra, body) catch |e| {
        disconnect(r);
        const code: u32 = if (e == error.InvalidResponse or e == error.HeaderTooLong) core.ERROR_HTTP_INVALID_SERVER_RESPONSE else netError(e);
        core.completed(r.obj, 0, code);
        return fail(code);
    };
    core.completed(r.obj, 1, 0);
    return 1;
}

pub fn HttpSendRequestA(h: ?*anyopaque, hdr: ?[*]const u8, len: DWORD, opt: ?*const anyopaque, opt_len: DWORD) callconv(cc) BOOL {
    const r = requestOf(h) orelse return 0;
    const t = headerText(u8, hdr, if (hdr != null and len == 0) std.math.maxInt(u32) else len) orelse return fail(core.ERROR_NOT_ENOUGH_MEMORY);
    defer a.free(t);
    const body: []const u8 = if (opt) |p| @as([*]const u8, @ptrCast(p))[0..opt_len] else "";
    return sendRequest(r, t, body);
}

pub fn HttpSendRequestW(h: ?*anyopaque, hdr: ?[*]const u16, len: DWORD, opt: ?*const anyopaque, opt_len: DWORD) callconv(cc) BOOL {
    const r = requestOf(h) orelse return 0;
    const t = headerText(u16, hdr, if (hdr != null and len == 0) std.math.maxInt(u32) else len) orelse return fail(core.ERROR_NOT_ENOUGH_MEMORY);
    defer a.free(t);
    const body: []const u8 = if (opt) |p| @as([*]const u8, @ptrCast(p))[0..opt_len] else "";
    return sendRequest(r, t, body);
}

// A BODY WRITTEN IN PIECES: HttpSendRequestEx sends the head (the
// length from dwBufferTotal), InternetWriteFile the body,
// HttpEndRequest reads the response

pub fn Buffers(comptime T: type) type {
    return extern struct {
        dwStructSize: u32,
        Next: ?*@This(),
        lpcszHeader: ?[*]const T,
        dwHeadersLength: u32,
        dwHeadersTotal: u32,
        lpvBuffer: ?*anyopaque,
        dwBufferLength: u32,
        dwBufferTotal: u32,
        dwOffsetLow: u32,
        dwOffsetHigh: u32,
    };
}

fn sendEx(comptime T: type, h: ?*anyopaque, in_p: ?*const anyopaque) BOOL {
    const in: ?*align(1) const Buffers(T) = @ptrCast(in_p);
    const r = requestOf(h) orelse return 0;
    var extra: []u8 = &.{};
    defer a.free(extra);
    var total: u64 = 0;
    var first: []const u8 = "";
    if (in) |b| {
        extra = headerText(T, b.lpcszHeader, if (b.lpcszHeader != null and b.dwHeadersLength == 0) std.math.maxInt(u32) else b.dwHeadersLength) orelse return fail(core.ERROR_NOT_ENOUGH_MEMORY);
        total = b.dwBufferTotal;
        if (b.lpvBuffer) |p| first = @as([*]const u8, @ptrCast(p))[0..b.dwBufferLength];
        if (total < first.len) total = first.len;
    } else extra = a.alloc(u8, 0) catch return fail(core.ERROR_NOT_ENOUGH_MEMORY);
    resetResponse(r);
    dial(r) catch |e| {
        disconnect(r);
        return fail(netError(e));
    };
    sendHead(r, extra, total) catch |e| {
        disconnect(r);
        return fail(netError(e));
    };
    if (first.len > 0) send(r, first) catch |e| {
        disconnect(r);
        return fail(netError(e));
    };
    r.streaming = true;
    core.completed(r.obj, 1, 0);
    return 1;
}

pub fn HttpSendRequestExA(h: ?*anyopaque, in: ?*const anyopaque, _: ?*anyopaque, _: DWORD, _: usize) callconv(cc) BOOL {
    return sendEx(u8, h, in);
}

pub fn HttpSendRequestExW(h: ?*anyopaque, in: ?*const anyopaque, _: ?*anyopaque, _: DWORD, _: usize) callconv(cc) BOOL {
    return sendEx(u16, h, in);
}

pub fn InternetWriteFile(h: ?*anyopaque, buf: ?*const anyopaque, len: DWORD, written: ?*DWORD) callconv(cc) BOOL {
    const r = requestOf(h) orelse return 0;
    if (!r.streaming) return fail(core.ERROR_INTERNET_INCORRECT_HANDLE_STATE);
    const p: [*]const u8 = @ptrCast(buf orelse return fail(core.ERROR_INVALID_PARAMETER));
    send(r, p[0..len]) catch |e| {
        disconnect(r);
        return fail(netError(e));
    };
    if (written) |wr| wr.* = len;
    core.completed(r.obj, 1, 0);
    return 1;
}

fn endRequest(h: ?*anyopaque) BOOL {
    const r = requestOf(h) orelse return 0;
    if (!r.streaming) return fail(core.ERROR_INTERNET_INCORRECT_HANDLE_STATE);
    r.streaming = false;
    var n: DWORD = @intCast(r.req_headers.items.len);
    core.notify(r.obj, core.STATUS_REQUEST_SENT, &n, 4);
    receiveHead(r) catch |e| {
        disconnect(r);
        const code: u32 = if (e == error.InvalidResponse or e == error.HeaderTooLong) core.ERROR_HTTP_INVALID_SERVER_RESPONSE else netError(e);
        return fail(code);
    };
    // a redirect: the body went with the connection, so 307 and 308
    // stay, the others go on as GET:
    var hops: usize = 0;
    while (hops < max_redirects) : (hops += 1) {
        const go = redirect(r, false) catch return fail(core.ERROR_HTTP_REDIRECT_FAILED);
        if (!go) break;
        exchange(r, "", "") catch |e| return fail(netError(e));
        break;
    }
    core.completed(r.obj, 1, 0);
    return 1;
}

pub fn HttpEndRequestA(h: ?*anyopaque, _: ?*anyopaque, _: DWORD, _: usize) callconv(cc) BOOL {
    return endRequest(h);
}

pub fn HttpEndRequestW(h: ?*anyopaque, _: ?*anyopaque, _: DWORD, _: usize) callconv(cc) BOOL {
    return endRequest(h);
}

// READING THE BODY

pub fn InternetReadFile(h: ?*anyopaque, buf: ?*anyopaque, len: DWORD, got: ?*DWORD) callconv(cc) BOOL {
    const r = requestOf(h) orelse return 0;
    const g = got orelse return fail(core.ERROR_INVALID_PARAMETER);
    g.* = 0;
    if (!r.sent) return fail(core.ERROR_INTERNET_INCORRECT_HANDLE_STATE);
    const out: [*]u8 = @ptrCast(buf orelse return fail(core.ERROR_INVALID_PARAMETER));
    // as Windows: the buffer filled unless the body ends:
    var n: usize = 0;
    while (n < len) {
        const k = readBody(r, out[n..len]) catch |e| {
            finish(r);
            if (n > 0) break;
            return fail(netError(e));
        };
        if (k == 0) break;
        n += k;
    }
    g.* = @intCast(n);
    core.completed(r.obj, 1, 0);
    return 1;
}

fn readEx(comptime T: type, h: ?*anyopaque, b: ?*anyopaque) BOOL {
    const x: *align(1) Buffers(T) = @ptrCast(b orelse return fail(core.ERROR_INVALID_PARAMETER));
    var got: DWORD = 0;
    if (InternetReadFile(h, x.lpvBuffer, x.dwBufferLength, &got) == 0) return 0;
    x.dwBufferLength = got;
    return 1;
}

pub fn InternetReadFileExA(h: ?*anyopaque, b: ?*anyopaque, _: DWORD, _: usize) callconv(cc) BOOL {
    return readEx(u8, h, b);
}

pub fn InternetReadFileExW(h: ?*anyopaque, b: ?*anyopaque, _: DWORD, _: usize) callconv(cc) BOOL {
    return readEx(u16, h, b);
}

pub fn InternetQueryDataAvailable(h: ?*anyopaque, avail: ?*DWORD, _: DWORD, _: usize) callconv(cc) BOOL {
    const r = requestOf(h) orelse return 0;
    const out = avail orelse return fail(core.ERROR_INVALID_PARAMETER);
    if (!r.sent) return fail(core.ERROR_INTERNET_INCORRECT_HANDLE_STATE);
    out.* = 0;
    switch (r.body) {
        .none, .done => {},
        .file => out.* = 8192,
        else => {
            if (r.rx_from == r.rx_to) _ = fill(r) catch |e| return fail(netError(e));
            var n: u64 = r.rx_to - r.rx_from;
            if (r.body == .length) n = @min(n, r.left);
            // a chunk's size line is in the buffer too: at most that much:
            if (r.body == .chunked and r.left > 0) n = @min(n, r.left);
            if (n == 0 and r.body != .to_close) n = 1;
            out.* = @intCast(n);
        },
    }
    core.completed(r.obj, 1, 0);
    return 1;
}

// QUERYING THE RESPONSE (HttpQueryInfo): a header by its number
// (or by name, HTTP_QUERY_CUSTOM), the status, the raw headers

const QUERY_FLAG_REQUEST_HEADERS: u32 = 0x80000000;
const QUERY_FLAG_SYSTEMTIME: u32 = 0x40000000;
const QUERY_FLAG_NUMBER: u32 = 0x20000000;
const QUERY_FLAG_COALESCE: u32 = 0x10000000;
const QUERY_FLAG_NUMBER64: u32 = 0x08000000;
const QUERY_VERSION = 18;
const QUERY_STATUS_CODE = 19;
const QUERY_STATUS_TEXT = 20;
const QUERY_RAW_HEADERS = 21;
const QUERY_RAW_HEADERS_CRLF = 22;
const QUERY_REQUEST_METHOD = 45;
const QUERY_CUSTOM = 65535;

// Header names by HTTP_QUERY_ number
const names = [_][]const u8{
    "Mime-Version",          "Content-Type",              "Content-Transfer-Encoding", "Content-ID",
    "Content-Description",   "Content-Length",            "Content-Language",          "Allow",
    "Public",                "Date",                      "Expires",                   "Last-Modified",
    "Message-ID",            "URI",                       "Derived-From",              "Cost",
    "Link",                  "Pragma",                    "",                          "",
    "",                      "",                          "",                          "Connection",
    "Accept",                "Accept-Charset",            "Accept-Encoding",           "Accept-Language",
    "Authorization",         "Content-Encoding",          "Forwarded",                 "From",
    "If-Modified-Since",     "Location",                  "Orig-URI",                  "Referer",
    "Retry-After",           "Server",                    "Title",                     "User-Agent",
    "WWW-Authenticate",      "Proxy-Authenticate",        "Accept-Ranges",             "Set-Cookie",
    "Cookie",                "",                          "Refresh",                   "Content-Disposition",
    "Age",                   "Cache-Control",             "Content-Base",              "Content-Location",
    "Content-MD5",           "Content-Range",             "ETag",                      "Host",
    "If-Match",              "If-None-Match",             "If-Range",                  "If-Unmodified-Since",
    "Max-Forwards",          "Proxy-Authorization",       "Range",                     "Transfer-Encoding",
    "Upgrade",               "Vary",                      "Via",                       "Warning",
    "Expect",                "Proxy-Connection",          "Unless-Modified-Since",     "",
    "",                      "",                          "",                          "Proxy-Support",
    "Authentication-Info",   "",                          "",                          "X-Content-Type-Options",
    "P3P",                   "X-P2P-PeerDist",            "Translate",                 "X-UA-Compatible",
    "Default-Style",         "X-Frame-Options",           "X-XSS-Protection",          "Set-Cookie2",
    "DNT",                   "Keep-Alive",                "HTTP2-Settings",            "Strict-Transport-Security",
    "Sec-Token-Binding",     "Include-Referred-Token-Binding-ID", "Public-Key-Pins",   "Public-Key-Pins-Report-Only",
};

// The answer: bytes (A) or UTF-16 (W) into buf of len bytes; on
// success len is its length without the 0, else the size needed
fn answer(wide: bool, text: []const u8, buf: ?*anyopaque, len: *DWORD) BOOL {
    if (!wide) {
        if (buf == null or len.* < text.len + 1) {
            len.* = @intCast(text.len + 1);
            return fail(core.ERROR_INSUFFICIENT_BUFFER);
        }
        const o: [*]u8 = @ptrCast(buf.?);
        @memcpy(o[0..text.len], text);
        o[text.len] = 0;
        len.* = @intCast(text.len);
        return 1;
    }
    const tmp = a.alloc(u16, text.len + 1) catch return fail(core.ERROR_NOT_ENOUGH_MEMORY);
    defer a.free(tmp);
    // toWide stops at nothing; RAW_HEADERS' 0s pass through:
    var n: usize = 0;
    var it = std.mem.splitScalar(u8, text, 0);
    var first = true;
    while (it.next()) |piece| {
        if (!first) {
            tmp[n] = 0;
            n += 1;
        }
        first = false;
        if (piece.len > 0) n += w.toWide(piece, tmp[n..]);
    }
    if (buf == null or len.* < (n + 1) * 2) {
        len.* = @intCast((n + 1) * 2);
        return fail(core.ERROR_INSUFFICIENT_BUFFER);
    }
    const o: [*]align(1) u16 = @ptrCast(buf.?);
    for (tmp[0..n], 0..) |c, i| o[i] = c;
    o[n] = 0;
    len.* = @intCast(n * 2);
    return 1;
}

fn queryInfo(wide: bool, h: ?*anyopaque, level: DWORD, buf: ?*anyopaque, len_in: ?*DWORD, index: ?*DWORD) BOOL {
    const r = requestOf(h) orelse return 0;
    const len = len_in orelse return fail(core.ERROR_INVALID_PARAMETER);
    const what = level & 0xFFFF;
    const mods = level & 0xFFFF0000;
    const request = mods & QUERY_FLAG_REQUEST_HEADERS != 0;
    if (!request and !r.sent) return fail(core.ERROR_INTERNET_INCORRECT_HANDLE_STATE);
    // the request's headers: after its request line:
    const req_hs = if (std.mem.indexOf(u8, r.req_headers.items, "\r\n")) |k| r.req_headers.items[k + 2 ..] else "";
    const hs = if (request) req_hs else r.resp_headers.items;
    var text: List = .empty;
    defer text.deinit(a);
    var idx: usize = if (index) |i| i.* else 0;
    var by_index = false;
    var status_line_b: [256]u8 = undefined;
    switch (what) {
        QUERY_STATUS_CODE => text.writer(a).print("{d}", .{r.status}) catch {},
        QUERY_STATUS_TEXT => text.appendSlice(a, r.status_text.items) catch {},
        QUERY_VERSION => text.appendSlice(a, if (request) r.version else r.resp_version.items) catch {},
        QUERY_REQUEST_METHOD => text.appendSlice(a, r.verb) catch {},
        QUERY_RAW_HEADERS, QUERY_RAW_HEADERS_CRLF => {
            const first = if (request)
                std.mem.trimRight(u8, r.req_headers.items[0 .. std.mem.indexOf(u8, r.req_headers.items, "\r\n") orelse 0], "\r\n")
            else
                std.fmt.bufPrint(&status_line_b, "{s} {d} {s}", .{ r.resp_version.items, r.status, r.status_text.items }) catch "";
            const crlf = what == QUERY_RAW_HEADERS_CRLF;
            text.appendSlice(a, first) catch {};
            text.appendSlice(a, if (crlf) "\r\n" else "\x00") catch {};
            var it = std.mem.splitSequence(u8, hs, "\r\n");
            while (it.next()) |l| {
                if (l.len == 0) continue;
                text.appendSlice(a, l) catch {};
                text.appendSlice(a, if (crlf) "\r\n" else "\x00") catch {};
            }
            if (crlf) text.appendSlice(a, "\r\n") catch {};
        },
        else => {
            var name_b: [256]u8 = undefined;
            const name: []const u8 = if (what == QUERY_CUSTOM) blk: {
                const p = buf orelse return fail(core.ERROR_INVALID_PARAMETER);
                break :blk if (wide) w.fromWide(@ptrCast(@alignCast(p)), -1, &name_b) else std.mem.span(@as([*:0]const u8, @ptrCast(p)));
            } else if (what < names.len and names[what].len > 0) names[what] else return fail(core.ERROR_HTTP_HEADER_NOT_FOUND);
            const name_copy = a.dupe(u8, name) catch return fail(core.ERROR_NOT_ENOUGH_MEMORY);
            defer a.free(name_copy);
            if (mods & QUERY_FLAG_COALESCE != 0) {
                var i: usize = 0;
                while (headerValue(hs, name_copy, i)) |v| : (i += 1) {
                    if (i > 0) text.appendSlice(a, ", ") catch {};
                    text.appendSlice(a, v) catch {};
                }
                if (i == 0) return fail(core.ERROR_HTTP_HEADER_NOT_FOUND);
            } else {
                const v = headerValue(hs, name_copy, idx) orelse return fail(core.ERROR_HTTP_HEADER_NOT_FOUND);
                text.appendSlice(a, v) catch {};
                by_index = true;
            }
        },
    }
    if (mods & (QUERY_FLAG_NUMBER | QUERY_FLAG_NUMBER64) != 0) {
        const size: u32 = if (mods & QUERY_FLAG_NUMBER64 != 0) 8 else 4;
        if (buf == null or len.* < size) {
            len.* = size;
            return fail(core.ERROR_INSUFFICIENT_BUFFER);
        }
        const v = std.fmt.parseInt(u64, std.mem.trim(u8, text.items, " "), 10) catch return fail(core.ERROR_HTTP_INVALID_HEADER);
        if (size == 8) @as(*align(1) u64, @ptrCast(buf.?)).* = v else @as(*align(1) u32, @ptrCast(buf.?)).* = @truncate(v);
        len.* = size;
    } else if (mods & QUERY_FLAG_SYSTEMTIME != 0) {
        if (buf == null or len.* < @sizeOf(SYSTEMTIME)) {
            len.* = @sizeOf(SYSTEMTIME);
            return fail(core.ERROR_INSUFFICIENT_BUFFER);
        }
        var st: SYSTEMTIME = .{};
        if (!url.parseDate(text.items, &st)) return fail(core.ERROR_HTTP_INVALID_HEADER);
        @as(*align(1) SYSTEMTIME, @ptrCast(buf.?)).* = st;
        len.* = @sizeOf(SYSTEMTIME);
    } else if (answer(wide, text.items, buf, len) == 0) return 0;
    if (by_index) {
        idx += 1;
        if (index) |i| i.* = @intCast(idx);
    }
    return 1;
}

pub fn HttpQueryInfoA(h: ?*anyopaque, level: DWORD, buf: ?*anyopaque, len: ?*DWORD, index: ?*DWORD) callconv(cc) BOOL {
    return queryInfo(false, h, level, buf, len, index);
}

pub fn HttpQueryInfoW(h: ?*anyopaque, level: DWORD, buf: ?*anyopaque, len: ?*DWORD, index: ?*DWORD) callconv(cc) BOOL {
    return queryInfo(true, h, level, buf, len, index);
}

// A URL IN ONE CALL (InternetOpenUrl): http and https as a GET on a
// connection of the request's own, file: the file

fn openUrl(h: ?*anyopaque, u: []const u8, extra: []const u8, flags: u32, context: usize) ?*anyopaque {
    const s = core.objOf(h) orelse return failNull(core.ERROR_INVALID_HANDLE);
    if (s.kind != .session) return failNull(core.ERROR_INTERNET_INCORRECT_HANDLE_TYPE);
    const p = url.split(u8, u) orelse return failNull(core.ERROR_INTERNET_UNRECOGNIZED_SCHEME);
    if (p.number == 5) return openFile(s, u[p.path[0]..p.path[1]], context);
    if (p.number != 3 and p.number != 4) return failNull(core.ERROR_INTERNET_UNRECOGNIZED_SCHEME);
    const host = u[p.host[0]..p.host[1]];
    if (host.len == 0) return failNull(core.ERROR_INTERNET_INVALID_URL);
    const conn = core.newObj(.http, s, 0) orelse return failNull(core.ERROR_NOT_ENOUGH_MEMORY);
    conn.hidden = true;
    conn.host = core.dupe(host);
    conn.port = p.port;
    conn.user = core.dupe(u[p.user[0]..p.user[1]]);
    conn.pass = core.dupe(u[p.pass[0]..p.pass[1]]);
    const fl = flags | (if (p.number == 4) FLAG_SECURE else 0);
    const path = u[p.path[0]..p.extra[1]];
    const ho = openRequest(conn, "GET", path, "", "", &.{}, fl, context) orelse {
        _ = core.InternetCloseHandle(conn);
        return null;
    };
    const o = core.objOf(ho).?;
    if (sendRequest(o.req.?, extra, "") == 0) {
        const err = if (core.K()) |k| k.GetLastError() else core.ERROR_INTERNET_CANNOT_CONNECT;
        _ = core.InternetCloseHandle(ho);
        return failNull(err);
    }
    return ho;
}

// file:///C:/DIR/A.TXT, file://C:/DIR/A.TXT: C:\DIR\A.TXT
fn openFile(s: *Obj, path_in: []const u8, context: usize) ?*anyopaque {
    var path = path_in;
    if (path.len >= 3 and path[0] == '/' and path[2] == ':') path = path[1..];
    var b: [512]u8 = undefined;
    if (path.len >= b.len) return failNull(core.ERROR_INTERNET_INVALID_URL);
    var n: usize = 0;
    var i: usize = 0;
    while (i < path.len) : (i += 1) {
        var c = path[i];
        if (c == '%' and i + 2 < path.len) {
            c = std.fmt.parseInt(u8, path[i + 1 .. i + 3], 16) catch c;
            if (c != '%') i += 2;
        }
        b[n] = if (c == '/') '\\' else c;
        n += 1;
    }
    const f = zdos.open(b[0..n], .read) catch return failNull(core.ERROR_FILE_NOT_FOUND);
    const conn = core.newObj(.http, s, 0) orelse {
        f.close();
        return failNull(core.ERROR_NOT_ENOUGH_MEMORY);
    };
    conn.hidden = true;
    const ho = openRequest(conn, "GET", path_in, "", "", &.{}, 0, context) orelse {
        f.close();
        _ = core.InternetCloseHandle(conn);
        return null;
    };
    const r = core.objOf(ho).?.req.?;
    r.file = f;
    r.body = .file;
    r.sent = true;
    r.status = 200;
    r.status_text.appendSlice(a, "OK") catch {};
    r.resp_version.appendSlice(a, "HTTP/1.0") catch {};
    return ho;
}

pub fn InternetOpenUrlA(h: ?*anyopaque, u: CA, hdr: ?[*]const u8, len: DWORD, flags: DWORD, context: usize) callconv(cc) ?*anyopaque {
    const s = url.spanA(u) orelse return failNull(core.ERROR_INVALID_PARAMETER);
    const t = headerText(u8, hdr, if (hdr != null and len == 0) std.math.maxInt(u32) else len) orelse return failNull(core.ERROR_NOT_ENOUGH_MEMORY);
    defer a.free(t);
    return openUrl(h, s, t, flags, context);
}

pub fn InternetOpenUrlW(h: ?*anyopaque, u: CW, hdr: ?[*]const u16, len: DWORD, flags: DWORD, context: usize) callconv(cc) ?*anyopaque {
    const s = url.utf8(u) orelse return failNull(core.ERROR_INVALID_PARAMETER);
    defer a.free(s);
    const t = headerText(u16, hdr, if (hdr != null and len == 0) std.math.maxInt(u32) else len) orelse return failNull(core.ERROR_NOT_ENOUGH_MEMORY);
    defer a.free(t);
    return openUrl(h, s, t, flags, context);
}
