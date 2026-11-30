// ParseURL: a URL's scheme and what follows its colon (pointers into
// the caller's string), the scheme's number
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../shlwapi.zig");
const cc = core.cc;
const HR = i32;

const S_OK = zdos.win32.S_OK;
const E_POINTER = zdos.win32.E_POINTER;
const URL_E_INVALID_SYNTAX: HR = @bitCast(@as(u32, 0x80041001));

const Parsed = zdos.shlwapi_api.PARSEDURL;

// URL_SCHEME_*: their numbers in order, from FTP (1); 0 unknown
const schemes = [_][]const u8{
    "ftp",             "http",            "gopher",     "mailto",
    "news",            "nntp",            "telnet",     "wais",
    "file",            "mk",              "https",      "shell",
    "snews",           "local",           "javascript", "vbscript",
    "about",           "res",             "ms-shell-rooted",
    "ms-shell-idlist", "ms-help",         "ms-shell-device",
    "*",               "search-ms",       "search",     "knownfolder",
};
const URL_SCHEME_UNKNOWN: u32 = 0;

fn number(comptime T: type, p: []const T) u32 {
    for (schemes, 1..) |s, i| {
        if (s.len != p.len) continue;
        for (s, p) |x, y| {
            if (y > 127 or std.ascii.toLower(@intCast(y)) != x) break;
        } else return @intCast(i);
    }
    return URL_SCHEME_UNKNOWN;
}

// Letters, digits, '+', '-', '.' before the colon; one character
// alone is a drive letter, not a scheme
fn parse(comptime T: type, url: ?[*:0]const T, out: ?*Parsed(T)) HR {
    const r = out orelse return E_POINTER;
    const u = url orelse return E_POINTER;
    if (r.cbSize != @sizeOf(Parsed(T))) return E_POINTER;
    const s = std.mem.span(u);
    var i: usize = 0;
    while (i < s.len and s[i] != ':') : (i += 1) {
        const c = s[i];
        if (c > 127) return URL_E_INVALID_SYNTAX;
        if (!std.ascii.isAlphanumeric(@intCast(c)) and c != '+' and c != '-' and c != '.') return URL_E_INVALID_SYNTAX;
    }
    if (i == s.len or i < 2) return URL_E_INVALID_SYNTAX;
    r.pszProtocol = u;
    r.cchProtocol = @intCast(i);
    r.pszSuffix = u + i + 1;
    r.cchSuffix = @intCast(s.len - i - 1);
    r.nScheme = number(T, s[0..i]);
    return S_OK;
}

pub fn ParseURLW(url: ?[*:0]const u16, out: ?*Parsed(u16)) callconv(cc) HR {
    return parse(u16, url, out);
}

pub fn ParseURLA(url: ?[*:0]const u8, out: ?*Parsed(u8)) callconv(cc) HR {
    return parse(u8, url, out);
}
