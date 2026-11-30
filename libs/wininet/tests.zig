// WININET.ZDL's URLs and HTTP dates as a browser or an updater uses
// them: a link cracked into its parts, a page's relative links, a
// cache's Last-Modified
const std = @import("std");
const t = @import("../test_util.zig");
const lib = @import("../wininet.zig").zdos_library;
const k = @import("zdos").kernel_api;
const W = t.W;

const URL_COMPONENTSW = extern struct {
    dwStructSize: u32 = @sizeOf(URL_COMPONENTSW),
    lpszScheme: ?[*]u16 = null,
    dwSchemeLength: u32 = 1,
    nScheme: i32 = 0,
    lpszHostName: ?[*]u16 = null,
    dwHostNameLength: u32 = 1,
    nPort: u16 = 0,
    lpszUserName: ?[*]u16 = null,
    dwUserNameLength: u32 = 1,
    lpszPassword: ?[*]u16 = null,
    dwPasswordLength: u32 = 1,
    lpszUrlPath: ?[*]u16 = null,
    dwUrlPathLength: u32 = 1,
    lpszExtraInfo: ?[*]u16 = null,
    dwExtraInfoLength: u32 = 1,
};

fn part(comptime want: []const u8, p: ?[*]u16, n: u32) !void {
    const w = std.unicode.utf8ToUtf16LeStringLiteral(want);
    try std.testing.expectEqualSlices(u16, w, p.?[0..n]);
}

test "URLs: cracked into parts" {
    t.host();
    var uc: URL_COMPONENTSW = .{};
    try t.ok(lib.InternetCrackUrlW(W("https://ann:pw@host.example:8443/p/a.htm?x=1#top"), 0, 0, &uc));
    try t.eq(@as(i32, 4), uc.nScheme); // INTERNET_SCHEME_HTTPS
    try part("host.example", uc.lpszHostName, uc.dwHostNameLength);
    try t.eq(@as(u16, 8443), uc.nPort);
    try part("ann", uc.lpszUserName, uc.dwUserNameLength);
    try part("pw", uc.lpszPassword, uc.dwPasswordLength);
    try part("/p/a.htm", uc.lpszUrlPath, uc.dwUrlPathLength);
    try part("?x=1#top", uc.lpszExtraInfo, uc.dwExtraInfoLength);
    uc = .{};
    try t.ok(lib.InternetCrackUrlW(W("http://example.org"), 0, 0, &uc));
    try t.eq(@as(u16, 80), uc.nPort); // the scheme's
    try t.eq(@as(u32, 0), uc.dwUrlPathLength);
    uc = .{};
    try t.no(lib.InternetCrackUrlW(W("not a url"), 0, 0, &uc));
}

test "URLs: relative links, canonical form" {
    t.host();
    var out: [256]u16 = undefined;
    var n: u32 = out.len;
    try t.ok(lib.InternetCombineUrlW(W("http://a.org/b/c.htm"), W("../d.htm"), &out, &n, 0));
    try t.eqW("http://a.org/d.htm", &out);
    n = out.len;
    try t.ok(lib.InternetCombineUrlW(W("http://a.org/b/c.htm"), W("/x?y"), &out, &n, 0));
    try t.eqW("http://a.org/x?y", &out);
    n = out.len;
    try t.ok(lib.InternetCanonicalizeUrlW(W("http://a.org/b c/./d/../e"), &out, &n, 0));
    try t.eqW("http://a.org/b%20c/e", &out);
}

test "HTTP dates" {
    t.host();
    const st: k.SYSTEMTIME = .{ .wYear = 2024, .wMonth = 6, .wDayOfWeek = 6, .wDay = 15, .wHour = 13, .wMinute = 45, .wSecond = 30, .wMilliseconds = 0 };
    var out: [64]u16 = undefined;
    try t.ok(lib.InternetTimeFromSystemTimeW(&st, 0, &out, @sizeOf(@TypeOf(out)))); // INTERNET_RFC1123_FORMAT
    try t.eqW("Sat, 15 Jun 2024 13:45:30 GMT", &out);
    var back: k.SYSTEMTIME = undefined;
    try t.ok(lib.InternetTimeToSystemTimeW(W("Sun, 06 Nov 1994 08:49:37 GMT"), &back, 0));
    try t.eq(@as(u16, 1994), back.wYear);
    try t.eq(@as(u16, 11), back.wMonth);
    try t.eq(@as(u16, 37), back.wSecond);
}
