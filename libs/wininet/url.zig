// URLS: a URL's parts (InternetCrackUrl) and back (InternetCreateUrl),
// canonical forms, a relative URL against a base, and HTTP's dates.
// A forms: UTF-8 (ZDOS's code page); W forms: UTF-16.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../wininet.zig");
const w = zdos.win32;
const cc = w.cc;
const BOOL = w.BOOL;
const DWORD = w.DWORD;
const CA = ?[*:0]const u8;
const CW = ?[*:0]const u16;
const SYSTEMTIME = zdos.kernel_api.SYSTEMTIME;
const a = zdos.allocator;

pub const ICU_ESCAPE: u32 = 0x80000000;
pub const ICU_DECODE: u32 = 0x10000000;
pub const ICU_NO_ENCODE: u32 = 0x20000000;
pub const ICU_NO_META: u32 = 0x08000000;
pub const ICU_ENCODE_SPACES_ONLY: u32 = 0x04000000;
pub const ICU_BROWSER_MODE: u32 = 0x02000000;
pub const ICU_ENCODE_PERCENT: u32 = 0x00001000;

pub const Scheme = struct { s: []const u8, n: i32, port: u16 };
pub const schemes = [_]Scheme{
    .{ .s = "ftp", .n = 1, .port = 21 },   .{ .s = "gopher", .n = 2, .port = 70 },
    .{ .s = "http", .n = 3, .port = 80 },  .{ .s = "https", .n = 4, .port = 443 },
    .{ .s = "file", .n = 5, .port = 0 },   .{ .s = "news", .n = 6, .port = 119 },
    .{ .s = "mailto", .n = 7, .port = 0 },
};

fn schemeOf(name: []const u8) ?Scheme {
    for (schemes) |x| if (std.ascii.eqlIgnoreCase(x.s, name)) return x;
    return null;
}

fn schemeByNumber(n: i32) ?Scheme {
    for (schemes) |x| if (x.n == n) return x;
    return null;
}

// A URL's parts, as offsets into its text
pub const Parts = struct {
    scheme: [2]usize,
    user: [2]usize,
    pass: [2]usize,
    host: [2]usize,
    port: u16,
    path: [2]usize,
    extra: [2]usize,
    number: i32,
};

pub fn split(comptime T: type, url: []const T) ?Parts {
    const n = url.len;
    const colon = std.mem.indexOfScalar(T, url, ':') orelse return null;
    var name: [16]u8 = undefined;
    const sl = @min(colon, name.len);
    for (url[0..sl], 0..) |c, i| name[i] = if (c < 128) std.ascii.toLower(@intCast(c)) else '?';
    var p: Parts = .{ .scheme = .{ 0, colon }, .user = .{ colon + 1, colon + 1 }, .pass = .{ colon + 1, colon + 1 }, .host = .{ colon + 1, colon + 1 }, .port = 0, .path = .{ 0, 0 }, .extra = .{ 0, 0 }, .number = -1 };
    if (schemeOf(name[0..sl])) |s| {
        p.number = s.n;
        p.port = s.port;
    }
    var at = colon + 1;
    if (at + 1 < n and url[at] == '/' and url[at + 1] == '/') {
        at += 2;
        var end = at;
        while (end < n and url[end] != '/' and url[end] != '?' and url[end] != '#' and url[end] != '\\') end += 1;
        var host_from = at;
        if (std.mem.lastIndexOfScalar(T, url[at..end], '@')) |k| {
            const cred = url[at .. at + k];
            if (std.mem.indexOfScalar(T, cred, ':')) |c| {
                p.user = .{ at, at + c };
                p.pass = .{ at + c + 1, at + k };
            } else p.user = .{ at, at + k };
            host_from = at + k + 1;
        }
        var host_to = end;
        if (std.mem.lastIndexOfScalar(T, url[host_from..end], ':')) |c| {
            var v: u32 = 0;
            for (url[host_from + c + 1 .. end]) |d| {
                if (d < '0' or d > '9') break;
                v = v * 10 + @as(u32, @intCast(d - '0'));
            }
            p.port = @truncate(v);
            host_to = host_from + c;
        }
        p.host = .{ host_from, host_to };
        at = end;
    }
    var path_to = at;
    while (path_to < n and url[path_to] != '?' and url[path_to] != '#') path_to += 1;
    p.path = .{ at, path_to };
    p.extra = .{ path_to, n };
    return p;
}

// URL_COMPONENTS, A (u8) or W (u16)
pub fn Components(comptime T: type) type {
    return extern struct {
        dwStructSize: u32,
        lpszScheme: ?[*]T,
        dwSchemeLength: u32,
        nScheme: i32,
        lpszHostName: ?[*]T,
        dwHostNameLength: u32,
        nPort: u16,
        lpszUserName: ?[*]T,
        dwUserNameLength: u32,
        lpszPassword: ?[*]T,
        dwPasswordLength: u32,
        lpszUrlPath: ?[*]T,
        dwUrlPathLength: u32,
        lpszExtraInfo: ?[*]T,
        dwExtraInfoLength: u32,
    };
}

fn hexValue(c: u32) ?u8 {
    return switch (c) {
        '0'...'9' => @intCast(c - '0'),
        'a'...'f' => @intCast(c - 'a' + 10),
        'A'...'F' => @intCast(c - 'A' + 10),
        else => null,
    };
}

// A part: pointed to in the URL (no buffer), or copied (decoded
// with ICU_DECODE), or not wanted (length 0 and no buffer)
fn part(comptime T: type, url: []const T, r: [2]usize, ptr: *?[*]T, len: *u32, decode: bool) bool {
    if (len.* == 0 and ptr.* == null) return true;
    const src = url[r[0]..r[1]];
    const out = ptr.* orelse {
        ptr.* = @constCast(url.ptr + r[0]);
        len.* = @intCast(src.len);
        return true;
    };
    var k: usize = 0;
    var i: usize = 0;
    while (i < src.len) : (k += 1) {
        var c: T = src[i];
        i += 1;
        if (decode and c == '%' and i + 1 < src.len) {
            if (hexValue(src[i])) |hi| if (hexValue(src[i + 1])) |lo| {
                c = hi * 16 + lo;
                i += 2;
            };
        }
        if (k + 1 >= len.*) {
            len.* = @intCast(src.len + 1);
            core.setError(core.ERROR_INSUFFICIENT_BUFFER);
            return false;
        }
        out[k] = c;
    }
    out[k] = 0;
    len.* = @intCast(k);
    return true;
}

fn crack(comptime T: type, url_in: ?[*]const T, url_len: u32, flags: u32, uc_in: ?*anyopaque) BOOL {
    const url_p = url_in orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    const uc: *Components(T) = @ptrCast(@alignCast(uc_in orelse return core.fail(core.ERROR_INVALID_PARAMETER)));
    var n: usize = url_len;
    if (n == 0) {
        while (url_p[n] != 0) n += 1;
    }
    const url = url_p[0..n];
    const p = split(T, url) orelse return core.fail(core.ERROR_INTERNET_UNRECOGNIZED_SCHEME);
    const decode = flags & ICU_DECODE != 0;
    uc.nScheme = p.number;
    uc.nPort = p.port;
    var ok = part(T, url, p.scheme, &uc.lpszScheme, &uc.dwSchemeLength, false);
    ok = part(T, url, p.user, &uc.lpszUserName, &uc.dwUserNameLength, decode) and ok;
    ok = part(T, url, p.pass, &uc.lpszPassword, &uc.dwPasswordLength, decode) and ok;
    ok = part(T, url, p.host, &uc.lpszHostName, &uc.dwHostNameLength, decode) and ok;
    ok = part(T, url, p.path, &uc.lpszUrlPath, &uc.dwUrlPathLength, decode) and ok;
    ok = part(T, url, p.extra, &uc.lpszExtraInfo, &uc.dwExtraInfoLength, decode) and ok;
    return @intFromBool(ok);
}

pub fn InternetCrackUrlA(url: ?[*]const u8, len: DWORD, flags: DWORD, uc: ?*anyopaque) callconv(cc) BOOL {
    return crack(u8, url, len, flags, uc);
}

pub fn InternetCrackUrlW(url: ?[*]const u16, len: DWORD, flags: DWORD, uc: ?*anyopaque) callconv(cc) BOOL {
    return crack(u16, url, len, flags, uc);
}

// TEXT IN, TEXT OUT: A and W forms share UTF-8 workers

pub fn spanA(p: CA) ?[]const u8 {
    return if (p) |s| std.mem.span(s) else null;
}

// UTF-16 to UTF-8, the caller's to free
pub fn utf8(p: CW) ?[]u8 {
    const s = p orelse return null;
    const n = w.wideLen(s);
    const buf = a.alloc(u8, n * 3 + 1) catch return null;
    defer a.free(buf);
    return a.dupe(u8, w.fromWide(s, @intCast(n), buf)) catch null;
}

// The answer into out (cap characters, the 0 counted): its length
// back in cap, or the size needed and ERROR_INSUFFICIENT_BUFFER
pub fn give(comptime T: type, text: []const u8, out: ?[*]T, cap: ?*DWORD) BOOL {
    const c = cap orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    if (T == u8) {
        if (out == null or c.* < text.len + 1) {
            c.* = @intCast(text.len + 1);
            return core.fail(core.ERROR_INSUFFICIENT_BUFFER);
        }
        @memcpy(out.?[0..text.len], text);
        out.?[text.len] = 0;
        c.* = @intCast(text.len);
        return 1;
    }
    var tmp = a.alloc(u16, text.len + 1) catch return core.fail(core.ERROR_NOT_ENOUGH_MEMORY);
    defer a.free(tmp);
    const n = if (text.len == 0) 0 else w.toWide(text, tmp);
    if (out == null or c.* < n + 1) {
        c.* = @intCast(n + 1);
        return core.fail(core.ERROR_INSUFFICIENT_BUFFER);
    }
    @memcpy(out.?[0..n], tmp[0..n]);
    out.?[n] = 0;
    c.* = @intCast(n);
    return 1;
}

// CREATING A URL from its parts (ICU_ESCAPE: unsafe characters of
// the path escaped)
fn compPart(comptime T: type, p: ?[*]T, len: u32, buf: []u8) []const u8 {
    const s = p orelse return "";
    var n: usize = len;
    if (n == 0) {
        while (s[n] != 0) n += 1;
    }
    if (T == u8) return s[0..n];
    return w.fromWide(@ptrCast(s), @intCast(n), buf);
}

fn create(comptime T: type, uc_in: ?*anyopaque, flags: u32, out: ?[*]T, cap: ?*DWORD) BOOL {
    const uc: *Components(T) = @ptrCast(@alignCast(uc_in orelse return core.fail(core.ERROR_INVALID_PARAMETER)));
    var b: [6][1024]u8 = undefined;
    var scheme = compPart(T, uc.lpszScheme, uc.dwSchemeLength, &b[0]);
    if (scheme.len == 0) if (schemeByNumber(uc.nScheme)) |s| {
        scheme = s.s;
    };
    const host = compPart(T, uc.lpszHostName, uc.dwHostNameLength, &b[1]);
    const user = compPart(T, uc.lpszUserName, uc.dwUserNameLength, &b[2]);
    const pass = compPart(T, uc.lpszPassword, uc.dwPasswordLength, &b[3]);
    const path = compPart(T, uc.lpszUrlPath, uc.dwUrlPathLength, &b[4]);
    const extra = compPart(T, uc.lpszExtraInfo, uc.dwExtraInfoLength, &b[5]);
    var text: std.ArrayListUnmanaged(u8) = .empty;
    defer text.deinit(a);
    const wr = text.writer(a);
    wr.print("{s}:", .{scheme}) catch return core.fail(core.ERROR_NOT_ENOUGH_MEMORY);
    const s = schemeOf(scheme);
    if (host.len > 0 or (s != null and s.?.n != 7)) {
        wr.writeAll("//") catch {};
        if (user.len > 0) {
            wr.writeAll(user) catch {};
            if (pass.len > 0) wr.print(":{s}", .{pass}) catch {};
            wr.writeAll("@") catch {};
        }
        wr.writeAll(host) catch {};
        if (uc.nPort != 0 and (s == null or s.?.port != uc.nPort)) wr.print(":{d}", .{uc.nPort}) catch {};
    }
    if (path.len > 0 and path[0] != '/' and host.len > 0) wr.writeAll("/") catch {};
    if (flags & ICU_ESCAPE != 0) escape(wr, path, false) catch {} else wr.writeAll(path) catch {};
    wr.writeAll(extra) catch {};
    return give(T, text.items, out, cap);
}

pub fn InternetCreateUrlA(uc: ?*anyopaque, flags: DWORD, out: ?[*]u8, cap: ?*DWORD) callconv(cc) BOOL {
    return create(u8, uc, flags, out, cap);
}

pub fn InternetCreateUrlW(uc: ?*anyopaque, flags: DWORD, out: ?[*]u16, cap: ?*DWORD) callconv(cc) BOOL {
    return create(u16, uc, flags, out, cap);
}

// CANONICAL FORMS: %xx decoded (ICU_DECODE), unsafe characters
// escaped (not with ICU_NO_ENCODE; only spaces with
// ICU_ENCODE_SPACES_ONLY), "." and ".." taken out of the path
// (not with ICU_NO_META), HTTP's backslashes made slashes

fn unsafe(c: u8, percent: bool) bool {
    if (c <= ' ' or c == 127) return true;
    return switch (c) {
        '<', '>', '"', '{', '}', '|', '\\', '^', '`' => true,
        '%' => percent,
        else => false,
    };
}

fn escape(wr: anytype, s: []const u8, percent: bool) !void {
    for (s) |c| {
        if (unsafe(c, percent)) try wr.print("%{X:0>2}", .{c}) else try wr.writeByte(c);
    }
}

// "." and ".." segments out of a path
fn removeDots(path: []const u8, out: *std.ArrayListUnmanaged(u8)) !void {
    var segs: std.ArrayListUnmanaged([]const u8) = .empty;
    defer segs.deinit(a);
    var it = std.mem.splitScalar(u8, path, '/');
    var first = true;
    var last: []const u8 = "";
    while (it.next()) |seg| {
        last = seg;
        if (first) {
            first = false;
            if (seg.len == 0) continue;
        }
        if (std.mem.eql(u8, seg, ".")) continue;
        if (std.mem.eql(u8, seg, "..")) {
            if (segs.items.len > 0) _ = segs.pop();
            continue;
        }
        try segs.append(a, seg);
    }
    if (path.len > 0 and path[0] == '/') try out.append(a, '/');
    for (segs.items, 0..) |seg, i| {
        if (i > 0) try out.append(a, '/');
        try out.appendSlice(a, seg);
    }
    // a path ending in /. or /.. ends with /:
    if ((std.mem.eql(u8, last, ".") or std.mem.eql(u8, last, "..")) and segs.items.len > 0) try out.append(a, '/');
}

pub fn canonical(url_in: []const u8, flags: u32, out: *std.ArrayListUnmanaged(u8)) !void {
    var url = url_in;
    var decoded: std.ArrayListUnmanaged(u8) = .empty;
    defer decoded.deinit(a);
    if (flags & ICU_DECODE != 0) {
        var i: usize = 0;
        while (i < url.len) : (i += 1) {
            if (url[i] == '%' and i + 2 < url.len) if (hexValue(url[i + 1])) |hi| if (hexValue(url[i + 2])) |lo| {
                try decoded.append(a, hi * 16 + lo);
                i += 2;
                continue;
            };
            try decoded.append(a, url[i]);
        }
        url = decoded.items;
    }
    const p = split(u8, url);
    var path_from: usize = 0;
    var path_to: usize = url.len;
    var http = false;
    if (p) |x| {
        path_from = x.path[0];
        path_to = x.path[1];
        http = x.number == 3 or x.number == 4;
    }
    var head = std.ArrayListUnmanaged(u8).empty;
    defer head.deinit(a);
    try head.appendSlice(a, url[0..path_from]);
    var path: std.ArrayListUnmanaged(u8) = .empty;
    defer path.deinit(a);
    try path.appendSlice(a, url[path_from..path_to]);
    if (http) for (path.items) |*c| {
        if (c.* == '\\') c.* = '/';
    };
    var tidy: std.ArrayListUnmanaged(u8) = .empty;
    defer tidy.deinit(a);
    if (flags & ICU_NO_META == 0 and p != null) try removeDots(path.items, &tidy) else try tidy.appendSlice(a, path.items);
    if (http and tidy.items.len == 0 and p != null and p.?.host[1] > p.?.host[0]) try tidy.append(a, '/');
    const wr = out.writer(a);
    try wr.writeAll(head.items);
    const rest = url[path_to..];
    for ([_][]const u8{ tidy.items, rest }) |piece| {
        if (flags & ICU_NO_ENCODE != 0) {
            try wr.writeAll(piece);
        } else if (flags & ICU_ENCODE_SPACES_ONLY != 0) {
            for (piece) |c| if (c == ' ') try wr.writeAll("%20") else try wr.writeByte(c);
        } else try escape(wr, piece, flags & ICU_ENCODE_PERCENT != 0);
    }
}

fn canon(comptime T: type, url: []const u8, out: ?[*]T, cap: ?*DWORD, flags: u32) BOOL {
    var text: std.ArrayListUnmanaged(u8) = .empty;
    defer text.deinit(a);
    canonical(url, flags, &text) catch return core.fail(core.ERROR_NOT_ENOUGH_MEMORY);
    return give(T, text.items, out, cap);
}

pub fn InternetCanonicalizeUrlA(url: CA, out: ?[*]u8, cap: ?*DWORD, flags: DWORD) callconv(cc) BOOL {
    return canon(u8, spanA(url) orelse return core.fail(core.ERROR_INVALID_PARAMETER), out, cap, flags);
}

pub fn InternetCanonicalizeUrlW(url: CW, out: ?[*]u16, cap: ?*DWORD, flags: DWORD) callconv(cc) BOOL {
    const u = utf8(url) orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    defer a.free(u);
    return canon(u16, u, out, cap, flags);
}

// A RELATIVE URL against a base (RFC 3986's merging), then canonical
pub fn combine(base: []const u8, rel: []const u8, out: *std.ArrayListUnmanaged(u8)) !void {
    // an absolute URL: as it is:
    if (split(u8, rel)) |r| if (r.scheme[1] > 1 and std.mem.indexOfAny(u8, rel[0..r.scheme[1]], "/?#") == null) {
        try out.appendSlice(a, rel);
        return;
    };
    const b = split(u8, base) orelse {
        try out.appendSlice(a, rel);
        return;
    };
    const scheme = base[0..b.scheme[1]];
    if (std.mem.startsWith(u8, rel, "//")) {
        try out.writer(a).print("{s}:{s}", .{ scheme, rel });
        return;
    }
    const authority_end = b.path[0];
    try out.appendSlice(a, base[0..authority_end]);
    if (rel.len == 0) {
        try out.appendSlice(a, base[b.path[0]..b.extra[0]]);
        try out.appendSlice(a, base[b.extra[0]..b.extra[1]]);
        return;
    }
    if (rel[0] == '/') {
        try out.appendSlice(a, rel);
        return;
    }
    const base_path = base[b.path[0]..b.path[1]];
    if (rel[0] == '?' or rel[0] == '#') {
        try out.appendSlice(a, base_path);
        if (rel[0] == '#') {
            if (std.mem.indexOfScalar(u8, base[b.extra[0]..b.extra[1]], '#')) |h| {
                try out.appendSlice(a, base[b.extra[0] .. b.extra[0] + h]);
            } else try out.appendSlice(a, base[b.extra[0]..b.extra[1]]);
        }
        try out.appendSlice(a, rel);
        return;
    }
    const dir = if (std.mem.lastIndexOfScalar(u8, base_path, '/')) |k| base_path[0 .. k + 1] else "/";
    try out.appendSlice(a, dir);
    try out.appendSlice(a, rel);
}

fn combined(comptime T: type, base: []const u8, rel: []const u8, out: ?[*]T, cap: ?*DWORD, flags: u32) BOOL {
    var joined: std.ArrayListUnmanaged(u8) = .empty;
    defer joined.deinit(a);
    combine(base, rel, &joined) catch return core.fail(core.ERROR_NOT_ENOUGH_MEMORY);
    return canon(T, joined.items, out, cap, flags);
}

pub fn InternetCombineUrlA(base: CA, rel: CA, out: ?[*]u8, cap: ?*DWORD, flags: DWORD) callconv(cc) BOOL {
    const b = spanA(base) orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    const r = spanA(rel) orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    return combined(u8, b, r, out, cap, flags);
}

pub fn InternetCombineUrlW(base: CW, rel: CW, out: ?[*]u16, cap: ?*DWORD, flags: DWORD) callconv(cc) BOOL {
    const b = utf8(base) orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    defer a.free(b);
    const r = utf8(rel) orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    defer a.free(r);
    return combined(u16, b, r, out, cap, flags);
}

// HTTP'S DATES: RFC 1123 ("Sun, 06 Nov 1994 08:49:37 GMT") out;
// that, RFC 850 and asctime's form in

const days = [_][]const u8{ "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" };
const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };

fn weekday(y: u32, m: u32, d: u32) u32 {
    // Sakamoto's:
    const t = [_]u32{ 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 };
    const yy = if (m < 3) y - 1 else y;
    return (yy + yy / 4 - yy / 100 + yy / 400 + t[m - 1] + d) % 7;
}

pub fn formatDate(st: *const SYSTEMTIME, buf: *[40]u8) ?[]const u8 {
    if (st.wMonth < 1 or st.wMonth > 12 or st.wDay < 1 or st.wDay > 31 or st.wYear < 1) return null;
    const wd = weekday(st.wYear, st.wMonth, st.wDay);
    return std.fmt.bufPrint(buf, "{s}, {d:0>2} {s} {d:0>4} {d:0>2}:{d:0>2}:{d:0>2} GMT", .{ days[wd], st.wDay, months[st.wMonth - 1], st.wYear, st.wHour, st.wMinute, st.wSecond }) catch null;
}

const RFC1123_BUFSIZE = 30;

pub fn InternetTimeFromSystemTimeA(st: ?*const SYSTEMTIME, rfc: DWORD, out: ?[*]u8, size: DWORD) callconv(cc) BOOL {
    if (rfc != 0) return core.fail(core.ERROR_INVALID_PARAMETER);
    var b: [40]u8 = undefined;
    const t = formatDate(st orelse return core.fail(core.ERROR_INVALID_PARAMETER), &b) orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    const o = out orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    if (size < RFC1123_BUFSIZE) return core.fail(core.ERROR_INSUFFICIENT_BUFFER);
    @memcpy(o[0..t.len], t);
    o[t.len] = 0;
    return 1;
}

// size in bytes, as Windows' W form counts it
pub fn InternetTimeFromSystemTimeW(st: ?*const SYSTEMTIME, rfc: DWORD, out: ?[*]u16, size: DWORD) callconv(cc) BOOL {
    if (rfc != 0) return core.fail(core.ERROR_INVALID_PARAMETER);
    var b: [40]u8 = undefined;
    const t = formatDate(st orelse return core.fail(core.ERROR_INVALID_PARAMETER), &b) orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    const o = out orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    if (size < RFC1123_BUFSIZE * 2) return core.fail(core.ERROR_INSUFFICIENT_BUFFER);
    for (t, 0..) |c, i| o[i] = c;
    o[t.len] = 0;
    return 1;
}

pub const InternetTimeFromSystemTime = InternetTimeFromSystemTimeA;

pub fn parseDate(text: []const u8, st: *SYSTEMTIME) bool {
    var day: ?u32 = null;
    var month: ?u32 = null;
    var year: ?u32 = null;
    var h: u32 = 0;
    var mi: u32 = 0;
    var s: u32 = 0;
    var it = std.mem.tokenizeAny(u8, text, " ,-\t");
    while (it.next()) |tok| {
        if (std.mem.indexOfScalar(u8, tok, ':') != null) {
            var f = std.mem.splitScalar(u8, tok, ':');
            h = std.fmt.parseInt(u32, f.next() orelse "0", 10) catch 0;
            mi = std.fmt.parseInt(u32, f.next() orelse "0", 10) catch 0;
            s = std.fmt.parseInt(u32, f.next() orelse "0", 10) catch 0;
            continue;
        }
        if (std.ascii.isAlphabetic(tok[0])) {
            if (tok.len >= 3) for (months, 1..) |m, k| {
                if (std.ascii.eqlIgnoreCase(tok[0..3], m)) month = @intCast(k);
            };
            continue;
        }
        const v = std.fmt.parseInt(u32, tok, 10) catch continue;
        if (day == null and v >= 1 and v <= 31 and tok.len <= 2) {
            day = v;
        } else year = if (v < 70) v + 2000 else if (v < 100) v + 1900 else v;
    }
    st.* = .{};
    st.wYear = @intCast(year orelse return false);
    st.wMonth = @intCast(month orelse return false);
    st.wDay = @intCast(day orelse return false);
    st.wDayOfWeek = @intCast(weekday(st.wYear, st.wMonth, st.wDay));
    st.wHour = @intCast(@min(h, 23));
    st.wMinute = @intCast(@min(mi, 59));
    st.wSecond = @intCast(@min(s, 59));
    return true;
}

pub fn InternetTimeToSystemTimeA(text: CA, st: ?*SYSTEMTIME, _: DWORD) callconv(cc) BOOL {
    const t = spanA(text) orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    if (!parseDate(t, st orelse return core.fail(core.ERROR_INVALID_PARAMETER))) return core.fail(core.ERROR_INVALID_PARAMETER);
    return 1;
}

pub fn InternetTimeToSystemTimeW(text: CW, st: ?*SYSTEMTIME, r: DWORD) callconv(cc) BOOL {
    _ = r;
    const t = utf8(text) orelse return core.fail(core.ERROR_INVALID_PARAMETER);
    defer a.free(t);
    if (!parseDate(t, st orelse return core.fail(core.ERROR_INVALID_PARAMETER))) return core.fail(core.ERROR_INVALID_PARAMETER);
    return 1;
}

pub const InternetTimeToSystemTime = InternetTimeToSystemTimeA;
