// WININET.ZDL: Win32's Internet client (wininet's): HTTP and HTTPS
// (TLS by ZCRYPT.ZDL) on ZDOS's sockets, URLs, cookies kept for
// the program's run.
// No FTP or Gopher, no proxies, no URL cache. One copy per program.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const Api = zdos.wininet_api.Api;
const url = @import("wininet/url.zig");
const http = @import("wininet/http.zig");

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("wininet/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

pub const cc = w.cc;
const BOOL = w.BOOL;
const DWORD = w.DWORD;
const CA = ?[*:0]const u8;
const CW = ?[*:0]const u16;
const a = zdos.allocator;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(20000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| {
        const M = for (.{ @This(), url, http }) |m| {
            if (@hasDecl(m, f.name)) break m;
        } else @compileError("no " ++ f.name);
        @field(t, f.name) = &@field(M, f.name);
    }
    break :blk t;
};

// ERRORS: Windows' numbers, the thread's last error (KERNEL's)

pub const ERROR_INVALID_HANDLE = 6;
pub const ERROR_NOT_ENOUGH_MEMORY = 8;
pub const ERROR_INVALID_PARAMETER = 87;
pub const ERROR_INSUFFICIENT_BUFFER = 122;
pub const ERROR_NO_MORE_ITEMS = 259;
pub const ERROR_FILE_NOT_FOUND = 2;
pub const ERROR_INTERNET_TIMEOUT = 12002;
pub const ERROR_INTERNET_INTERNAL_ERROR = 12004;
pub const ERROR_INTERNET_INVALID_URL = 12005;
pub const ERROR_INTERNET_UNRECOGNIZED_SCHEME = 12006;
pub const ERROR_INTERNET_NAME_NOT_RESOLVED = 12007;
pub const ERROR_INTERNET_INVALID_OPTION = 12009;
pub const ERROR_INTERNET_BAD_OPTION_LENGTH = 12010;
pub const ERROR_INTERNET_INVALID_OPERATION = 12016;
pub const ERROR_INTERNET_INCORRECT_HANDLE_TYPE = 12018;
pub const ERROR_INTERNET_INCORRECT_HANDLE_STATE = 12019;
pub const ERROR_INTERNET_CANNOT_CONNECT = 12029;
pub const ERROR_INTERNET_CONNECTION_ABORTED = 12030;
pub const ERROR_INTERNET_CONNECTION_RESET = 12031;
pub const ERROR_INTERNET_SEC_CERT_DATE_INVALID = 12037;
pub const ERROR_INTERNET_SEC_CERT_CN_INVALID = 12038;
pub const ERROR_INTERNET_INVALID_CA = 12045;
pub const ERROR_INTERNET_SECURITY_CHANNEL_ERROR = 12157;
pub const ERROR_HTTP_HEADER_NOT_FOUND = 12150;
pub const ERROR_HTTP_INVALID_SERVER_RESPONSE = 12152;
pub const ERROR_HTTP_INVALID_HEADER = 12153;
pub const ERROR_HTTP_HEADER_ALREADY_EXISTS = 12155;
pub const ERROR_HTTP_REDIRECT_FAILED = 12156;

var kernel: ?*const zdos.kernel_api.Api = null;

pub fn K() ?*const zdos.kernel_api.Api {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return null;
    return kernel;
}

pub fn setError(code: u32) void {
    if (K()) |k| k.SetLastError(code);
}

pub fn fail(code: u32) BOOL {
    setError(code);
    return 0;
}

pub fn failNull(code: u32) ?*anyopaque {
    setError(code);
    return null;
}

// HANDLES: a session (InternetOpen), a connection to a server
// (InternetConnect), a request (HttpOpenRequest, InternetOpenUrl);
// HINTERNET is the object's address, closing a parent closes its
// children

pub const Kind = enum(u32) { session = 1, ftp = 2, http = 3, request = 13 };

pub const Callback = *const fn (?*anyopaque, usize, DWORD, ?*anyopaque, DWORD) callconv(cc) void;

const obj_tag: u32 = 0x54454E49; // "INET"

pub const Obj = struct {
    tag: u32 = obj_tag,
    kind: Kind,
    parent: ?*Obj = null,
    children: ?*Obj = null,
    next: ?*Obj = null,
    context: usize = 0,
    callback: ?Callback = null,
    flags: u32 = 0,
    // a connection InternetOpenUrl made for its request alone:
    hidden: bool = false,
    async_mode: bool = false,
    agent: []u8 = &.{},
    host: []u8 = &.{},
    port: u16 = 0,
    user: []u8 = &.{},
    pass: []u8 = &.{},
    // ms, 0: no limit; SECURITY_FLAG_*
    recv_timeout: u32 = 0,
    send_timeout: u32 = 0,
    connect_timeout: u32 = 0,
    security: u32 = 0,
    req: ?*http.Request = null,
};

pub fn objOf(h: ?*anyopaque) ?*Obj {
    const o: *Obj = @ptrCast(@alignCast(h orelse return null));
    return if (o.tag == obj_tag) o else null;
}

pub fn newObj(kind: Kind, parent: ?*Obj, context: usize) ?*Obj {
    const o = a.create(Obj) catch return null;
    o.* = .{ .kind = kind, .parent = parent, .context = context };
    if (parent) |p| {
        o.callback = p.callback;
        o.async_mode = p.async_mode;
        o.recv_timeout = p.recv_timeout;
        o.send_timeout = p.send_timeout;
        o.connect_timeout = p.connect_timeout;
        o.security = p.security;
        o.next = p.children;
        p.children = o;
    }
    return o;
}

// The user agent: its session's
pub fn agentOf(o: *Obj) []const u8 {
    var x = o;
    while (x.parent) |p| x = p;
    return x.agent;
}

pub fn dupe(s: []const u8) []u8 {
    return a.dupe(u8, s) catch &.{};
}

fn freeStr(s: []u8) void {
    if (s.len > 0) a.free(s);
}

// STATUS CALLBACKS: for handles with a context value, as Windows

pub const STATUS_CONNECTING_TO_SERVER = 20;
pub const STATUS_CONNECTED_TO_SERVER = 21;
pub const STATUS_SENDING_REQUEST = 30;
pub const STATUS_REQUEST_SENT = 31;
pub const STATUS_RECEIVING_RESPONSE = 40;
pub const STATUS_RESPONSE_RECEIVED = 41;
pub const STATUS_HANDLE_CLOSING = 70;
pub const STATUS_REQUEST_COMPLETE = 100;
pub const STATUS_REDIRECT = 110;

pub fn notify(o: *Obj, status: DWORD, info: ?*anyopaque, len: DWORD) void {
    const cb = o.callback orelse return;
    if (o.context == 0) return;
    cb(o, o.context, status, info, len);
}

// INTERNET_ASYNC_RESULT
pub const AsyncResult = extern struct { dwResult: usize, dwError: DWORD };

// INTERNET_FLAG_ASYNC: the work is done at once all the same; the
// completion is reported as Windows' would be
pub fn completed(o: *Obj, result: usize, err: DWORD) void {
    if (!o.async_mode) return;
    var r: AsyncResult = .{ .dwResult = result, .dwError = err };
    notify(o, STATUS_REQUEST_COMPLETE, &r, @sizeOf(AsyncResult));
}

const INVALID_STATUS_CALLBACK: usize = std.math.maxInt(usize);

pub fn InternetSetStatusCallbackA(h: ?*anyopaque, f: ?*const anyopaque) callconv(cc) ?*const anyopaque {
    const o = objOf(h) orelse {
        setError(ERROR_INVALID_HANDLE);
        return @ptrFromInt(INVALID_STATUS_CALLBACK);
    };
    const old: ?*const anyopaque = if (o.callback) |c| @ptrCast(c) else null;
    o.callback = if (f) |p| @ptrCast(@alignCast(p)) else null;
    return old;
}

pub const InternetSetStatusCallbackW = InternetSetStatusCallbackA;
pub const InternetSetStatusCallback = InternetSetStatusCallbackA;

// SESSIONS AND CONNECTIONS

const INTERNET_FLAG_ASYNC: u32 = 0x10000000;
const INTERNET_SERVICE_HTTP: u32 = 3;

fn open(agent: []const u8, flags: u32) ?*anyopaque {
    const o = newObj(.session, null, 0) orelse return failNull(ERROR_NOT_ENOUGH_MEMORY);
    o.agent = dupe(agent);
    o.flags = flags;
    o.async_mode = flags & INTERNET_FLAG_ASYNC != 0;
    return o;
}

// The access type and proxy are taken and not used: connections go
// out directly
pub fn InternetOpenA(agent: CA, _: DWORD, _: CA, _: CA, flags: DWORD) callconv(cc) ?*anyopaque {
    return open(url.spanA(agent) orelse "", flags);
}

pub fn InternetOpenW(agent: CW, _: DWORD, _: CW, _: CW, flags: DWORD) callconv(cc) ?*anyopaque {
    const s = url.utf8(agent);
    defer if (s) |x| a.free(x);
    return open(s orelse "", flags);
}

fn connect(h: ?*anyopaque, server: []const u8, port: u16, user: []const u8, pass: []const u8, service: u32, flags: u32, context: usize) ?*anyopaque {
    const s = objOf(h) orelse return failNull(ERROR_INVALID_HANDLE);
    if (s.kind != .session) return failNull(ERROR_INTERNET_INCORRECT_HANDLE_TYPE);
    // FTP and Gopher aren't here:
    if (service != INTERNET_SERVICE_HTTP) return failNull(ERROR_INTERNET_INVALID_OPERATION);
    if (server.len == 0) return failNull(ERROR_INVALID_PARAMETER);
    const o = newObj(.http, s, context) orelse return failNull(ERROR_NOT_ENOUGH_MEMORY);
    o.host = dupe(server);
    o.port = port;
    o.user = dupe(user);
    o.pass = dupe(pass);
    o.flags = flags;
    completed(o, @intFromPtr(o), 0);
    return o;
}

pub fn InternetConnectA(h: ?*anyopaque, server: CA, port: u16, user: CA, pass: CA, service: DWORD, flags: DWORD, context: usize) callconv(cc) ?*anyopaque {
    return connect(h, url.spanA(server) orelse "", port, url.spanA(user) orelse "", url.spanA(pass) orelse "", service, flags, context);
}

pub fn InternetConnectW(h: ?*anyopaque, server: CW, port: u16, user: CW, pass: CW, service: DWORD, flags: DWORD, context: usize) callconv(cc) ?*anyopaque {
    const s = url.utf8(server);
    defer if (s) |x| a.free(x);
    const u = url.utf8(user);
    defer if (u) |x| a.free(x);
    const p = url.utf8(pass);
    defer if (p) |x| a.free(x);
    return connect(h, s orelse "", port, u orelse "", p orelse "", service, flags, context);
}

// top: the program's call (a hidden connection goes with its
// request)
fn close(o: *Obj, top: bool) void {
    while (o.children) |c| close(c, false);
    var hv: usize = @intFromPtr(o);
    notify(o, STATUS_HANDLE_CLOSING, &hv, @sizeOf(usize));
    if (o.req) |r| http.free(r);
    if (o.parent) |p| {
        var at = &p.children;
        while (at.*) |c| : (at = &c.next) {
            if (c == o) {
                at.* = o.next;
                break;
            }
        }
    }
    if (o.kind == .session) freeStr(o.agent);
    freeStr(o.host);
    freeStr(o.user);
    freeStr(o.pass);
    const hidden_parent = if (o.parent) |p| (if (p.hidden and top) p else null) else null;
    o.tag = 0;
    a.destroy(o);
    if (hidden_parent) |p| close(p, false);
}

pub fn InternetCloseHandle(h: ?*anyopaque) callconv(cc) BOOL {
    const o = objOf(h) orelse return fail(ERROR_INVALID_HANDLE);
    close(o, true);
    return 1;
}

// OPTIONS

const OPTION_CONNECT_TIMEOUT = 2;
const OPTION_CONNECT_RETRIES = 3;
const OPTION_SEND_TIMEOUT = 5;
const OPTION_RECEIVE_TIMEOUT = 6;
const OPTION_DATA_SEND_TIMEOUT = 7;
const OPTION_DATA_RECEIVE_TIMEOUT = 8;
const OPTION_HANDLE_TYPE = 9;
const OPTION_READ_BUFFER_SIZE = 12;
const OPTION_WRITE_BUFFER_SIZE = 13;
const OPTION_REQUEST_FLAGS = 23;
const OPTION_EXTENDED_ERROR = 24;
const OPTION_SECURITY_FLAGS = 31;
const OPTION_URL = 34;
const OPTION_PROXY = 38;
const OPTION_USER_AGENT = 41;
const OPTION_CONTEXT_VALUE = 45;
const OPTION_CONNECTED_STATE = 50;
const OPTION_VERSION = 40;
const OPTION_MAX_CONNS_PER_SERVER = 73;
const OPTION_MAX_CONNS_PER_1_0_SERVER = 74;

fn dword(buf: ?*anyopaque, len: DWORD) ?u32 {
    const p: *align(1) const u32 = @ptrCast(buf orelse return null);
    if (len < 4) return null;
    return p.*;
}

fn setOption(h: ?*anyopaque, option: DWORD, buf: ?*anyopaque, len: DWORD, wide: bool) BOOL {
    // a null handle: the process' defaults (kept nowhere: accepted):
    const o = objOf(h) orelse return if (h == null) 1 else fail(ERROR_INVALID_HANDLE);
    switch (option) {
        OPTION_CONNECT_TIMEOUT, OPTION_SEND_TIMEOUT, OPTION_RECEIVE_TIMEOUT, OPTION_DATA_SEND_TIMEOUT, OPTION_DATA_RECEIVE_TIMEOUT => {
            const v = dword(buf, len) orelse return fail(ERROR_INTERNET_BAD_OPTION_LENGTH);
            switch (option) {
                OPTION_CONNECT_TIMEOUT => o.connect_timeout = v,
                OPTION_SEND_TIMEOUT, OPTION_DATA_SEND_TIMEOUT => o.send_timeout = v,
                else => o.recv_timeout = v,
            }
            if (o.req) |r| http.applyTimeouts(o, r);
        },
        OPTION_SECURITY_FLAGS => o.security = dword(buf, len) orelse return fail(ERROR_INTERNET_BAD_OPTION_LENGTH),
        OPTION_CONTEXT_VALUE => {
            const p: *align(1) const usize = @ptrCast(buf orelse return fail(ERROR_INVALID_PARAMETER));
            if (len < @sizeOf(usize)) return fail(ERROR_INTERNET_BAD_OPTION_LENGTH);
            o.context = p.*;
        },
        OPTION_USER_AGENT => {
            const p = buf orelse return fail(ERROR_INVALID_PARAMETER);
            var b: [512]u8 = undefined;
            const s: []const u8 = if (wide) w.fromWide(@ptrCast(@alignCast(p)), -1, &b) else std.mem.span(@as([*:0]const u8, @ptrCast(p)));
            var root = o;
            while (root.parent) |up| root = up;
            freeStr(root.agent);
            root.agent = dupe(s);
        },
        // retries, buffer sizes, connection limits, proxies, the
        // connected state ... taken, nothing to change:
        else => {},
    }
    return 1;
}

pub fn InternetSetOptionA(h: ?*anyopaque, option: DWORD, buf: ?*anyopaque, len: DWORD) callconv(cc) BOOL {
    return setOption(h, option, buf, len, false);
}

pub fn InternetSetOptionW(h: ?*anyopaque, option: DWORD, buf: ?*anyopaque, len: DWORD) callconv(cc) BOOL {
    return setOption(h, option, buf, len, true);
}

fn putDword(buf: ?*anyopaque, len: ?*DWORD, v: u32) BOOL {
    const l = len orelse return fail(ERROR_INVALID_PARAMETER);
    if (buf == null or l.* < 4) {
        l.* = 4;
        return fail(ERROR_INSUFFICIENT_BUFFER);
    }
    @as(*align(1) u32, @ptrCast(buf.?)).* = v;
    l.* = 4;
    return 1;
}

// A text option: bytes (A) or UTF-16 (W), the length in bytes
fn putText(buf: ?*anyopaque, len: ?*DWORD, s: []const u8, wide: bool) BOOL {
    const l = len orelse return fail(ERROR_INVALID_PARAMETER);
    if (!wide) {
        if (buf == null or l.* < s.len + 1) {
            l.* = @intCast(s.len + 1);
            return fail(ERROR_INSUFFICIENT_BUFFER);
        }
        const o: [*]u8 = @ptrCast(buf.?);
        @memcpy(o[0..s.len], s);
        o[s.len] = 0;
        l.* = @intCast(s.len);
        return 1;
    }
    var tmp: [2048]u16 = undefined;
    const n = if (s.len == 0) 0 else w.toWide(s, &tmp);
    if (buf == null or l.* < (n + 1) * 2) {
        l.* = @intCast((n + 1) * 2);
        return fail(ERROR_INSUFFICIENT_BUFFER);
    }
    const o: [*]align(1) u16 = @ptrCast(buf.?);
    for (tmp[0..n], 0..) |c, i| o[i] = c;
    o[n] = 0;
    l.* = @intCast(n * 2);
    return 1;
}

const INTERNET_OPEN_TYPE_DIRECT = 1;

fn queryOption(h: ?*anyopaque, option: DWORD, buf: ?*anyopaque, len: ?*DWORD, wide: bool) BOOL {
    if (option == OPTION_VERSION) {
        // INTERNET_VERSION_INFO, 1.2:
        const l = len orelse return fail(ERROR_INVALID_PARAMETER);
        if (buf == null or l.* < 8) {
            l.* = 8;
            return fail(ERROR_INSUFFICIENT_BUFFER);
        }
        const p: *align(1) [2]u32 = @ptrCast(buf.?);
        p.* = .{ 1, 2 };
        l.* = 8;
        return 1;
    }
    // INTERNET_STATE_CONNECTED 1, _DISCONNECTED 2:
    if (option == OPTION_CONNECTED_STATE) return putDword(buf, len, if (connected()) 1 else 2);
    if (option == OPTION_PROXY) {
        // INTERNET_PROXY_INFO: direct, no proxy, no bypass list:
        const l = len orelse return fail(ERROR_INVALID_PARAMETER);
        const size = 4 + 2 * @sizeOf(usize) + (if (@sizeOf(usize) == 8) 4 else 0);
        if (buf == null or l.* < size) {
            l.* = size;
            return fail(ERROR_INSUFFICIENT_BUFFER);
        }
        const p: [*]u8 = @ptrCast(buf.?);
        @memset(p[0..size], 0);
        @as(*align(1) u32, @ptrCast(p)).* = INTERNET_OPEN_TYPE_DIRECT;
        l.* = size;
        return 1;
    }
    const o = objOf(h) orelse return fail(ERROR_INVALID_HANDLE);
    return switch (option) {
        OPTION_CONNECT_TIMEOUT => putDword(buf, len, o.connect_timeout),
        OPTION_SEND_TIMEOUT, OPTION_DATA_SEND_TIMEOUT => putDword(buf, len, o.send_timeout),
        OPTION_RECEIVE_TIMEOUT, OPTION_DATA_RECEIVE_TIMEOUT => putDword(buf, len, o.recv_timeout),
        OPTION_CONNECT_RETRIES => putDword(buf, len, 5),
        OPTION_READ_BUFFER_SIZE, OPTION_WRITE_BUFFER_SIZE => putDword(buf, len, 8192),
        OPTION_MAX_CONNS_PER_SERVER, OPTION_MAX_CONNS_PER_1_0_SERVER => putDword(buf, len, 8),
        OPTION_HANDLE_TYPE => putDword(buf, len, @intFromEnum(o.kind)),
        OPTION_SECURITY_FLAGS => putDword(buf, len, o.security),
        OPTION_REQUEST_FLAGS => putDword(buf, len, 0),
        OPTION_EXTENDED_ERROR => putDword(buf, len, 0),
        OPTION_CONTEXT_VALUE => blk: {
            const l = len orelse break :blk fail(ERROR_INVALID_PARAMETER);
            if (buf == null or l.* < @sizeOf(usize)) {
                l.* = @sizeOf(usize);
                break :blk fail(ERROR_INSUFFICIENT_BUFFER);
            }
            @as(*align(1) usize, @ptrCast(buf.?)).* = o.context;
            l.* = @sizeOf(usize);
            break :blk 1;
        },
        OPTION_USER_AGENT => putText(buf, len, agentOf(o), wide),
        OPTION_URL => blk: {
            const r = o.req orelse break :blk fail(ERROR_INTERNET_INCORRECT_HANDLE_TYPE);
            var b: [2048]u8 = undefined;
            break :blk putText(buf, len, http.urlOf(r, &b), wide);
        },
        else => fail(ERROR_INTERNET_INVALID_OPTION),
    };
}

pub fn InternetQueryOptionA(h: ?*anyopaque, option: DWORD, buf: ?*anyopaque, len: ?*DWORD) callconv(cc) BOOL {
    return queryOption(h, option, buf, len, false);
}

pub fn InternetQueryOptionW(h: ?*anyopaque, option: DWORD, buf: ?*anyopaque, len: ?*DWORD) callconv(cc) BOOL {
    return queryOption(h, option, buf, len, true);
}

// THE CONNECTION'S STATE: on a LAN when an interface has an address

const INTERNET_CONNECTION_LAN = 2;
const INTERNET_CONNECTION_CONFIGURED = 0x40;

fn connected() bool {
    var i: u32 = 0;
    while (zdos.net.interface(i)) |info| : (i += 1) {
        if (info.flags & abi.NetFlags.started != 0 and !std.mem.eql(u8, &info.address, &[4]u8{ 0, 0, 0, 0 })) return true;
    }
    return false;
}

pub fn InternetGetConnectedState(flags: ?*DWORD, _: DWORD) callconv(cc) BOOL {
    const on = connected();
    if (flags) |f| f.* = if (on) INTERNET_CONNECTION_LAN | INTERNET_CONNECTION_CONFIGURED else INTERNET_CONNECTION_CONFIGURED;
    return @intFromBool(on);
}

fn connectedEx(comptime T: type, flags: ?*DWORD, name: ?[*]T, len: DWORD) BOOL {
    const text = "LAN Connection";
    if (name) |n| if (len > 0) {
        const k = @min(text.len, len - 1);
        for (text[0..k], 0..) |c, i| n[i] = c;
        n[k] = 0;
    };
    return InternetGetConnectedState(flags, 0);
}

pub fn InternetGetConnectedStateExA(flags: ?*DWORD, name: ?[*]u8, len: DWORD, _: DWORD) callconv(cc) BOOL {
    return connectedEx(u8, flags, name, len);
}

pub fn InternetGetConnectedStateExW(flags: ?*DWORD, name: ?[*]u16, len: DWORD, _: DWORD) callconv(cc) BOOL {
    return connectedEx(u16, flags, name, len);
}

pub const InternetGetConnectedStateEx = InternetGetConnectedStateExA;

pub fn InternetAttemptConnect(_: DWORD) callconv(cc) DWORD {
    return 0;
}

// The server of the URL reached (a TCP connection made and closed),
// or without one, the connection's state
fn check(u: ?[]const u8) BOOL {
    const s = u orelse return if (connected()) 1 else fail(ERROR_INTERNET_CANNOT_CONNECT);
    const p = url.split(u8, s) orelse return fail(ERROR_INTERNET_INVALID_URL);
    const host = s[p.host[0]..p.host[1]];
    const sock = zdos.net.Socket.connectTo(host, if (p.port != 0) p.port else 80) catch return fail(ERROR_INTERNET_CANNOT_CONNECT);
    sock.close();
    return 1;
}

pub fn InternetCheckConnectionA(u: CA, _: DWORD, _: DWORD) callconv(cc) BOOL {
    return check(url.spanA(u));
}

pub fn InternetCheckConnectionW(u: CW, _: DWORD, _: DWORD) callconv(cc) BOOL {
    const s = url.utf8(u);
    defer if (s) |x| a.free(x);
    return check(s);
}

// FTP's last server message: there is none
fn lastResponse(comptime T: type, err: ?*DWORD, buf: ?[*]T, len: ?*DWORD) BOOL {
    if (err) |e| e.* = 0;
    if (len) |l| {
        if (buf) |b| if (l.* > 0) {
            b[0] = 0;
        };
        l.* = 0;
    }
    return 1;
}

pub fn InternetGetLastResponseInfoA(err: ?*DWORD, buf: ?[*]u8, len: ?*DWORD) callconv(cc) BOOL {
    return lastResponse(u8, err, buf, len);
}

pub fn InternetGetLastResponseInfoW(err: ?*DWORD, buf: ?[*]u16, len: ?*DWORD) callconv(cc) BOOL {
    return lastResponse(u16, err, buf, len);
}

// COOKIES: kept in the program for its run (no files), sent with its
// requests, taken from their responses

pub const Cookie = struct { domain: []u8, path: []u8, name: []u8, value: []u8 };
pub var jar: std.ArrayListUnmanaged(Cookie) = .empty;

fn domainMatch(host: []const u8, domain: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(host, domain)) return true;
    return host.len > domain.len and host[host.len - domain.len - 1] == '.' and std.ascii.eqlIgnoreCase(host[host.len - domain.len ..], domain);
}

// "name=value; domain=...; path=...; expires=..." for host's path
pub fn storeCookie(host: []const u8, path: []const u8, name_in: ?[]const u8, text: []const u8) bool {
    var parts = std.mem.splitScalar(u8, text, ';');
    const first = std.mem.trim(u8, parts.next() orelse "", " \t");
    var name: []const u8 = undefined;
    var value: []const u8 = undefined;
    if (name_in) |n| {
        name = n;
        value = first;
    } else {
        const eq = std.mem.indexOfScalar(u8, first, '=') orelse return false;
        name = std.mem.trim(u8, first[0..eq], " \t");
        value = std.mem.trim(u8, first[eq + 1 ..], " \t");
    }
    var domain: []const u8 = host;
    var cpath: []const u8 = path;
    var gone = false;
    while (parts.next()) |attr_raw| {
        const attr = std.mem.trim(u8, attr_raw, " \t");
        const eq = std.mem.indexOfScalar(u8, attr, '=') orelse continue;
        const k = std.mem.trim(u8, attr[0..eq], " \t");
        const v = std.mem.trim(u8, attr[eq + 1 ..], " \t");
        if (std.ascii.eqlIgnoreCase(k, "domain")) domain = std.mem.trimLeft(u8, v, ".");
        if (std.ascii.eqlIgnoreCase(k, "path")) cpath = v;
        if (std.ascii.eqlIgnoreCase(k, "max-age") and std.mem.eql(u8, v, "0")) gone = true;
    }
    if (name.len == 0) return false;
    var i: usize = 0;
    while (i < jar.items.len) {
        const c = jar.items[i];
        if (std.ascii.eqlIgnoreCase(c.domain, domain) and std.mem.eql(u8, c.path, cpath) and std.mem.eql(u8, c.name, name)) {
            a.free(c.domain);
            a.free(c.path);
            a.free(c.name);
            a.free(c.value);
            _ = jar.orderedRemove(i);
            continue;
        }
        i += 1;
    }
    if (gone) return true;
    jar.append(a, .{ .domain = a.dupe(u8, domain) catch return false, .path = a.dupe(u8, cpath) catch return false, .name = a.dupe(u8, name) catch return false, .value = a.dupe(u8, value) catch return false }) catch return false;
    return true;
}

// "a=1; b=2" for host and path, into out
pub fn cookiesFor(host: []const u8, path: []const u8, only: ?[]const u8, out: *std.ArrayListUnmanaged(u8)) void {
    for (jar.items) |c| {
        if (!domainMatch(host, c.domain) or !std.mem.startsWith(u8, path, c.path)) continue;
        if (only) |n| if (!std.mem.eql(u8, n, c.name)) continue;
        if (out.items.len > 0) out.appendSlice(a, "; ") catch return;
        out.writer(a).print("{s}={s}", .{ c.name, c.value }) catch return;
    }
}

fn hostPath(u: []const u8) ?struct { []const u8, []const u8 } {
    const p = url.split(u8, u) orelse return null;
    const path = u[p.path[0]..p.path[1]];
    return .{ u[p.host[0]..p.host[1]], if (path.len == 0) "/" else path };
}

fn getCookie(comptime T: type, u: []const u8, name: ?[]const u8, out: ?[*]T, len: ?*DWORD) BOOL {
    const hp = hostPath(u) orelse return fail(ERROR_INTERNET_INVALID_URL);
    var text: std.ArrayListUnmanaged(u8) = .empty;
    defer text.deinit(a);
    cookiesFor(hp[0], hp[1], name, &text);
    if (text.items.len == 0) return fail(ERROR_NO_MORE_ITEMS);
    const l = len orelse return fail(ERROR_INVALID_PARAMETER);
    if (out == null) {
        // the size it takes:
        l.* = @intCast(text.items.len + 1);
        return 1;
    }
    return url.give(T, text.items, out, l);
}

pub fn InternetGetCookieA(u: CA, name: CA, out: ?[*]u8, len: ?*DWORD) callconv(cc) BOOL {
    return getCookie(u8, url.spanA(u) orelse return fail(ERROR_INVALID_PARAMETER), url.spanA(name), out, len);
}

pub fn InternetGetCookieW(u: CW, name: CW, out: ?[*]u16, len: ?*DWORD) callconv(cc) BOOL {
    const s = url.utf8(u) orelse return fail(ERROR_INVALID_PARAMETER);
    defer a.free(s);
    const n = url.utf8(name);
    defer if (n) |x| a.free(x);
    return getCookie(u16, s, n, out, len);
}

fn setCookie(u: []const u8, name: ?[]const u8, data: []const u8) BOOL {
    const hp = hostPath(u) orelse return fail(ERROR_INTERNET_INVALID_URL);
    return @intFromBool(storeCookie(hp[0], hp[1], name, data));
}

pub fn InternetSetCookieA(u: CA, name: CA, data: CA) callconv(cc) BOOL {
    return setCookie(url.spanA(u) orelse return fail(ERROR_INVALID_PARAMETER), url.spanA(name), url.spanA(data) orelse return fail(ERROR_INVALID_PARAMETER));
}

pub fn InternetSetCookieW(u: CW, name: CW, data: CW) callconv(cc) BOOL {
    const s = url.utf8(u) orelse return fail(ERROR_INVALID_PARAMETER);
    defer a.free(s);
    const n = url.utf8(name);
    defer if (n) |x| a.free(x);
    const d = url.utf8(data) orelse return fail(ERROR_INVALID_PARAMETER);
    defer a.free(d);
    return setCookie(s, n, d);
}

// THE URL CACHE: nothing is cached, so no entry is found

pub fn DeleteUrlCacheEntryA(_: CA) callconv(cc) BOOL {
    return fail(ERROR_FILE_NOT_FOUND);
}

pub fn DeleteUrlCacheEntryW(_: CW) callconv(cc) BOOL {
    return fail(ERROR_FILE_NOT_FOUND);
}

pub const DeleteUrlCacheEntry = DeleteUrlCacheEntryA;

pub fn GetUrlCacheEntryInfoA(_: CA, _: ?*anyopaque, _: ?*DWORD) callconv(cc) BOOL {
    return fail(ERROR_FILE_NOT_FOUND);
}

pub fn GetUrlCacheEntryInfoW(_: CW, _: ?*anyopaque, _: ?*DWORD) callconv(cc) BOOL {
    return fail(ERROR_FILE_NOT_FOUND);
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
