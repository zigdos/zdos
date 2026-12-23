// PATHS (SHLWAPI's Path* functions) on 0-ended strings in their
// buffers, MAX_PATH as Windows assumes; written once for both widths
// (C: u16 for the W functions, u8 for the A ones). '\' and '/' both
// separate; "C:\", "\" and "\\server\share" are roots.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../shlwapi.zig");
const w = zdos.win32;
const cc = core.cc;
const BOOL = w.BOOL;

const MAX_PATH = 260;

fn up(comptime C: type, c: C) C {
    return if (C == u16) w.upper(c) else std.ascii.toUpper(c);
}

fn sep(c: anytype) bool {
    return c == '\\' or c == '/';
}

fn len(comptime C: type, p: [*:0]const C) usize {
    return std.mem.len(p);
}

// Where the root ends: "C:\" 3, "C:" 2, "\\server\share\" past it,
// "\" 1; 0: none
fn rootLen(comptime C: type, p: []const C) usize {
    if (p.len >= 2 and p[1] == ':') return if (p.len >= 3 and sep(p[2])) 3 else 2;
    if (p.len >= 2 and sep(p[0]) and sep(p[1])) {
        var i: usize = 2;
        var parts: usize = 0;
        while (i < p.len) : (i += 1) if (sep(p[i])) {
            parts += 1;
            if (parts == 2) return i + 1;
        };
        return p.len;
    }
    if (p.len >= 1 and sep(p[0])) return 1;
    return 0;
}

fn fileNameAt(comptime C: type, p: []const C) usize {
    var i = p.len;
    while (i > 0) : (i -= 1) if (sep(p[i - 1]) or p[i - 1] == ':') return i;
    return 0;
}

fn extensionAt(comptime C: type, p: []const C) usize {
    const f = fileNameAt(C, p);
    var i = p.len;
    while (i > f) : (i -= 1) {
        if (p[i - 1] == '.') return i - 1;
        if (p[i - 1] == ' ') break;
    }
    return p.len;
}

fn set(comptime C: type, dst: [*]C, s: []const C) void {
    const n = @min(s.len, MAX_PATH - 1);
    std.mem.copyForwards(C, dst[0..n], s[0..n]);
    dst[n] = 0;
}

// "." gone, ".." takes the component before (not past the root); one
// '\' between components, a trailing one kept
fn canonical(comptime C: type, src: []const C, out: *[MAX_PATH]C) []C {
    const root = rootLen(C, src);
    var n: usize = @min(root, MAX_PATH - 1);
    for (src[0..n], 0..) |c, i| out[i] = if (c == '/') '\\' else c;
    var parts: [128][]const C = undefined;
    var count: usize = 0;
    var it = std.mem.tokenizeAny(C, src[root..], &[_]C{ '\\', '/' });
    while (it.next()) |part| {
        if (part.len == 1 and part[0] == '.') continue;
        if (part.len == 2 and part[0] == '.' and part[1] == '.') {
            if (count > 0) count -= 1;
            continue;
        }
        if (count < parts.len) {
            parts[count] = part;
            count += 1;
        }
    }
    for (parts[0..count], 0..) |part, i| {
        if (i > 0 and n < MAX_PATH - 1) {
            out[n] = '\\';
            n += 1;
        }
        const k = @min(part.len, MAX_PATH - 1 - n);
        @memcpy(out[n..][0..k], part[0..k]);
        n += k;
    }
    if (count > 0 and src.len > root and sep(src[src.len - 1]) and n < MAX_PATH - 1) {
        out[n] = '\\';
        n += 1;
    }
    return out[0..n];
}

fn exists(comptime C: type, p: [*:0]const C) ?zdos.DirEntry {
    var buf: [MAX_PATH * 3]u8 = undefined;
    const s: []const u8 = if (C == u16) w.fromWide(p, -1, &buf) else std.mem.span(p);
    return zdos.stat(s) catch null;
}

// THE FUNCTIONS, generic

fn FileExists(comptime C: type) fn (?[*:0]const C) callconv(cc) BOOL {
    return struct {
        fn f(p: ?[*:0]const C) callconv(cc) BOOL {
            return @intFromBool(exists(C, p orelse return 0) != null);
        }
    }.f;
}

fn IsDirectory(comptime C: type) fn (?[*:0]const C) callconv(cc) BOOL {
    return struct {
        fn f(p: ?[*:0]const C) callconv(cc) BOOL {
            const e = exists(C, p orelse return 0) orelse return 0;
            return if (e.is_dir) 0x10 else 0; // FILE_ATTRIBUTE_DIRECTORY
        }
    }.f;
}

fn FindFileName(comptime C: type) fn (?[*:0]const C) callconv(cc) ?[*:0]const C {
    return struct {
        fn f(p: ?[*:0]const C) callconv(cc) ?[*:0]const C {
            const s = p orelse return null;
            return s + fileNameAt(C, std.mem.span(s));
        }
    }.f;
}

fn FindExtension(comptime C: type) fn (?[*:0]const C) callconv(cc) ?[*:0]const C {
    return struct {
        fn f(p: ?[*:0]const C) callconv(cc) ?[*:0]const C {
            const s = p orelse return null;
            return s + extensionAt(C, std.mem.span(s));
        }
    }.f;
}

fn RemoveFileSpec(comptime C: type) fn (?[*:0]C) callconv(cc) BOOL {
    return struct {
        fn f(p: ?[*:0]C) callconv(cc) BOOL {
            const s = p orelse return 0;
            const t = std.mem.span(s);
            const root = rootLen(C, t);
            var i = fileNameAt(C, t);
            if (i <= root) {
                if (t.len == root) return 0;
                s[root] = 0;
                return 1;
            }
            // the separator before the name goes too:
            while (i > root and sep(t[i - 1])) i -= 1;
            s[i] = 0;
            return 1;
        }
    }.f;
}

fn AddBackslash(comptime C: type) fn (?[*:0]C) callconv(cc) ?[*:0]C {
    return struct {
        fn f(p: ?[*:0]C) callconv(cc) ?[*:0]C {
            const s = p orelse return null;
            const n = len(C, s);
            if (n > 0 and !sep(s[n - 1])) {
                if (n + 1 >= MAX_PATH) return null;
                s[n] = '\\';
                s[n + 1] = 0;
                return s + n + 1;
            }
            return s + n;
        }
    }.f;
}

fn RemoveBackslash(comptime C: type) fn (?[*:0]C) callconv(cc) ?[*:0]C {
    return struct {
        fn f(p: ?[*:0]C) callconv(cc) ?[*:0]C {
            const s = p orelse return null;
            const n = len(C, s);
            if (n > 0 and sep(s[n - 1]) and n > rootLen(C, s[0..n])) {
                s[n - 1] = 0;
                return s + n - 1;
            }
            return s + n;
        }
    }.f;
}

fn Canonicalize(comptime C: type) fn (?[*]C, ?[*:0]const C) callconv(cc) BOOL {
    return struct {
        fn f(dst: ?[*]C, src: ?[*:0]const C) callconv(cc) BOOL {
            const d = dst orelse return 0;
            var out: [MAX_PATH]C = undefined;
            const r = canonical(C, std.mem.span(src orelse return 0), &out);
            set(C, d, r);
            return 1;
        }
    }.f;
}

fn absolute(comptime C: type, s: []const C) bool {
    return rootLen(C, s) > 0;
}

fn Combine(comptime C: type) fn (?[*]C, ?[*:0]const C, ?[*:0]const C) callconv(cc) ?[*]C {
    return struct {
        fn f(dst: ?[*]C, dir: ?[*:0]const C, file: ?[*:0]const C) callconv(cc) ?[*]C {
            const d = dst orelse return null;
            var both: [MAX_PATH * 2]C = undefined;
            var n: usize = 0;
            const fs: []const C = if (file) |x| std.mem.span(x) else &.{};
            const ds: []const C = if (dir) |x| std.mem.span(x) else &.{};
            if (fs.len > 0 and absolute(C, fs) and !(fs.len >= 1 and sep(fs[0]) and !(fs.len >= 2 and sep(fs[1])) and ds.len >= 2 and ds[1] == ':')) {
                @memcpy(both[0..@min(fs.len, both.len)], fs[0..@min(fs.len, both.len)]);
                n = @min(fs.len, both.len);
            } else if (fs.len > 0 and sep(fs[0]) and ds.len >= 2 and ds[1] == ':') {
                // "\x" on "C:\y": the drive's root:
                both[0] = ds[0];
                both[1] = ':';
                n = 2;
                const k = @min(fs.len, both.len - n);
                @memcpy(both[n..][0..k], fs[0..k]);
                n += k;
            } else {
                n = @min(ds.len, both.len);
                @memcpy(both[0..n], ds[0..n]);
                if (fs.len > 0) {
                    if (n > 0 and !sep(both[n - 1]) and n < both.len) {
                        both[n] = '\\';
                        n += 1;
                    }
                    const k = @min(fs.len, both.len - n);
                    @memcpy(both[n..][0..k], fs[0..k]);
                    n += k;
                }
            }
            if (n == 0) {
                d[0] = '\\';
                d[1] = 0;
                return d;
            }
            var out: [MAX_PATH]C = undefined;
            set(C, d, canonical(C, both[0..n], &out));
            return d;
        }
    }.f;
}

fn Append(comptime C: type) fn (?[*:0]C, ?[*:0]const C) callconv(cc) BOOL {
    return struct {
        fn f(p: ?[*:0]C, more: ?[*:0]const C) callconv(cc) BOOL {
            const s = p orelse return 0;
            var m: []const C = if (more) |x| std.mem.span(x) else &.{};
            // a relative "more" (its leading separators dropped):
            if (!(m.len >= 2 and m[1] == ':') and !(m.len >= 2 and sep(m[0]) and sep(m[1]))) {
                while (m.len > 0 and sep(m[0])) m = m[1..];
            }
            var copy: [MAX_PATH]C = undefined;
            const n = len(C, s);
            @memcpy(copy[0..n], s[0..n]);
            copy[n] = 0;
            var mz: [MAX_PATH]C = undefined;
            const k = @min(m.len, MAX_PATH - 1);
            @memcpy(mz[0..k], m[0..k]);
            mz[k] = 0;
            return @intFromBool(Combine(C)(s, @ptrCast(&copy), @ptrCast(&mz)) != null);
        }
    }.f;
}

fn IsRelative(comptime C: type) fn (?[*:0]const C) callconv(cc) BOOL {
    return struct {
        fn f(p: ?[*:0]const C) callconv(cc) BOOL {
            return @intFromBool(!absolute(C, std.mem.span(p orelse return 1)));
        }
    }.f;
}

fn IsRoot(comptime C: type) fn (?[*:0]const C) callconv(cc) BOOL {
    return struct {
        fn f(p: ?[*:0]const C) callconv(cc) BOOL {
            const s = std.mem.span(p orelse return 0);
            const r = rootLen(C, s);
            // "C:\", "\", "\\server\share": nothing past the root:
            return @intFromBool(r > 0 and r == s.len and !(r == 2 and s[1] == ':'));
        }
    }.f;
}

fn StripPath(comptime C: type) fn (?[*:0]C) callconv(cc) void {
    return struct {
        fn f(p: ?[*:0]C) callconv(cc) void {
            const s = p orelse return;
            const t = std.mem.span(s);
            const i = fileNameAt(C, t);
            if (i == 0) return;
            std.mem.copyForwards(C, s[0 .. t.len - i], t[i..]);
            s[t.len - i] = 0;
        }
    }.f;
}

fn StripToRoot(comptime C: type) fn (?[*:0]C) callconv(cc) BOOL {
    return struct {
        fn f(p: ?[*:0]C) callconv(cc) BOOL {
            const s = p orelse return 0;
            const r = rootLen(C, std.mem.span(s));
            if (r == 0) return 0;
            s[r] = 0;
            return 1;
        }
    }.f;
}

fn RemoveExtension(comptime C: type) fn (?[*:0]C) callconv(cc) void {
    return struct {
        fn f(p: ?[*:0]C) callconv(cc) void {
            const s = p orelse return;
            s[extensionAt(C, std.mem.span(s))] = 0;
        }
    }.f;
}

fn RenameExtension(comptime C: type) fn (?[*:0]C, ?[*:0]const C) callconv(cc) BOOL {
    return struct {
        fn f(p: ?[*:0]C, ext: ?[*:0]const C) callconv(cc) BOOL {
            const s = p orelse return 0;
            const e = std.mem.span(ext orelse return 0);
            const at = extensionAt(C, std.mem.span(s));
            if (at + e.len >= MAX_PATH) return 0;
            @memcpy(s[at..][0..e.len], e);
            s[at + e.len] = 0;
            return 1;
        }
    }.f;
}

fn AddExtension(comptime C: type) fn (?[*:0]C, ?[*:0]const C) callconv(cc) BOOL {
    return struct {
        fn f(p: ?[*:0]C, ext: ?[*:0]const C) callconv(cc) BOOL {
            const s = p orelse return 0;
            const t = std.mem.span(s);
            if (extensionAt(C, t) != t.len) return 1;
            const dot = [_]C{ '.', 'e', 'x', 'e', 0 };
            const e: []const C = if (ext) |x| std.mem.span(x) else dot[0..4];
            if (t.len + e.len >= MAX_PATH) return 0;
            @memcpy(s[t.len..][0..e.len], e);
            s[t.len + e.len] = 0;
            return 1;
        }
    }.f;
}

fn QuoteSpaces(comptime C: type) fn (?[*:0]C) callconv(cc) BOOL {
    return struct {
        fn f(p: ?[*:0]C) callconv(cc) BOOL {
            const s = p orelse return 0;
            const t = std.mem.span(s);
            if (std.mem.indexOfScalar(C, t, ' ') == null or t.len + 2 >= MAX_PATH) return 0;
            std.mem.copyBackwards(C, s[1 .. t.len + 1], t);
            s[0] = '"';
            s[t.len + 1] = '"';
            s[t.len + 2] = 0;
            return 1;
        }
    }.f;
}

fn UnquoteSpaces(comptime C: type) fn (?[*:0]C) callconv(cc) BOOL {
    return struct {
        fn f(p: ?[*:0]C) callconv(cc) BOOL {
            const s = p orelse return 0;
            const t = std.mem.span(s);
            if (t.len < 2 or t[0] != '"' or t[t.len - 1] != '"') return 0;
            std.mem.copyForwards(C, s[0 .. t.len - 2], t[1 .. t.len - 1]);
            s[t.len - 2] = 0;
            return 1;
        }
    }.f;
}

// * and ? against a name, case ignored
fn glob(comptime C: type, pat: []const C, name: []const C) bool {
    if (pat.len == 0) return name.len == 0;
    if (pat[0] == '*') {
        var i: usize = 0;
        while (i <= name.len) : (i += 1) if (glob(C, pat[1..], name[i..])) return true;
        return false;
    }
    if (name.len == 0) return false;
    if (pat[0] != '?' and up(C, pat[0]) != up(C, name[0])) return false;
    return glob(C, pat[1..], name[1..]);
}

// One pattern or several, ';' between (blanks around them ignored)
fn MatchSpec(comptime C: type) fn (?[*:0]const C, ?[*:0]const C) callconv(cc) BOOL {
    return struct {
        fn f(file: ?[*:0]const C, spec: ?[*:0]const C) callconv(cc) BOOL {
            const name_full = std.mem.span(file orelse return 0);
            const name = name_full[fileNameAt(C, name_full)..];
            var it = std.mem.splitScalar(C, std.mem.span(spec orelse return 0), ';');
            while (it.next()) |raw| {
                const pat = std.mem.trim(C, raw, &[_]C{' '});
                if (pat.len == 0) continue;
                // "*.*" matches names without a dot too:
                if (pat.len == 3 and pat[0] == '*' and pat[1] == '.' and pat[2] == '*') return 1;
                if (glob(C, pat, name)) return 1;
            }
            return 0;
        }
    }.f;
}

fn GetArgs(comptime C: type) fn (?[*:0]const C) callconv(cc) ?[*:0]const C {
    return struct {
        fn f(p: ?[*:0]const C) callconv(cc) ?[*:0]const C {
            const s = p orelse return null;
            var quoted = false;
            var i: usize = 0;
            while (s[i] != 0) : (i += 1) {
                if (s[i] == '"') quoted = !quoted;
                if (s[i] == ' ' and !quoted) return s + i + 1;
            }
            return s + i;
        }
    }.f;
}

fn SkipRoot(comptime C: type) fn (?[*:0]const C) callconv(cc) ?[*:0]const C {
    return struct {
        fn f(p: ?[*:0]const C) callconv(cc) ?[*:0]const C {
            const s = p orelse return null;
            const r = rootLen(C, std.mem.span(s));
            return if (r == 0) null else s + r;
        }
    }.f;
}

// THE EXPORTED ONES

pub const PathFileExistsW = FileExists(u16);
pub const PathFileExistsA = FileExists(u8);
pub const PathIsDirectoryW = IsDirectory(u16);
pub const PathIsDirectoryA = IsDirectory(u8);
pub const PathFindFileNameW = FindFileName(u16);
pub const PathFindFileNameA = FindFileName(u8);
pub const PathFindExtensionW = FindExtension(u16);
pub const PathFindExtensionA = FindExtension(u8);
pub const PathRemoveFileSpecW = RemoveFileSpec(u16);
pub const PathRemoveFileSpecA = RemoveFileSpec(u8);
pub const PathAddBackslashW = AddBackslash(u16);
pub const PathAddBackslashA = AddBackslash(u8);
pub const PathRemoveBackslashW = RemoveBackslash(u16);
pub const PathRemoveBackslashA = RemoveBackslash(u8);
pub const PathCanonicalizeW = Canonicalize(u16);
pub const PathCanonicalizeA = Canonicalize(u8);
pub const PathCombineW = Combine(u16);
pub const PathCombineA = Combine(u8);
pub const PathAppendW = Append(u16);
pub const PathAppendA = Append(u8);
pub const PathIsRelativeW = IsRelative(u16);
pub const PathIsRelativeA = IsRelative(u8);
pub const PathIsRootW = IsRoot(u16);
pub const PathIsRootA = IsRoot(u8);
pub const PathStripPathW = StripPath(u16);
pub const PathStripPathA = StripPath(u8);
pub const PathStripToRootW = StripToRoot(u16);
pub const PathRemoveExtensionW = RemoveExtension(u16);
pub const PathRemoveExtensionA = RemoveExtension(u8);
pub const PathRenameExtensionW = RenameExtension(u16);
pub const PathRenameExtensionA = RenameExtension(u8);
pub const PathAddExtensionW = AddExtension(u16);
pub const PathQuoteSpacesW = QuoteSpaces(u16);
pub const PathUnquoteSpacesW = UnquoteSpaces(u16);
pub const PathMatchSpecW = MatchSpec(u16);
pub const PathMatchSpecA = MatchSpec(u8);
pub const PathGetArgsW = GetArgs(u16);
pub const PathSkipRootW = SkipRoot(u16);

pub fn PathRemoveArgsW(p: ?[*:0]u16) callconv(cc) void {
    const s = p orelse return;
    const args = PathGetArgsW(s) orelse return;
    var i = @intFromPtr(args) - @intFromPtr(s);
    i /= 2;
    if (i > 0 and s[i - 1] == ' ') s[i - 1] = 0;
}

pub fn PathIsUNCW(p: ?[*:0]const u16) callconv(cc) BOOL {
    const s = p orelse return 0;
    return @intFromBool(sep(s[0]) and s[0] != 0 and sep(s[1]));
}

pub fn PathIsNetworkPathW(p: ?[*:0]const u16) callconv(cc) BOOL {
    return PathIsUNCW(p);
}

// "scheme:" of two letters or more ("C:" is a drive)
pub fn PathIsURLW(p: ?[*:0]const u16) callconv(cc) BOOL {
    const s = std.mem.span(p orelse return 0);
    const colon = std.mem.indexOfScalar(u16, s, ':') orelse return 0;
    if (colon < 2) return 0;
    for (s[0..colon]) |c| if (!(c < 128 and (std.ascii.isAlphanumeric(@intCast(c)) or c == '+' or c == '-' or c == '.'))) return 0;
    return 1;
}

pub fn PathGetDriveNumberW(p: ?[*:0]const u16) callconv(cc) i32 {
    const s = p orelse return -1;
    if (s[0] == 0 or s[1] != ':') return -1;
    const c = w.upper(s[0]);
    return if (c >= 'A' and c <= 'Z') @intCast(c - 'A') else -1;
}

pub fn PathBuildRootW(out: ?[*]u16, drive: i32) callconv(cc) ?[*]u16 {
    const o = out orelse return null;
    if (drive < 0 or drive > 25) {
        o[0] = 0;
        return o;
    }
    o[0] = @intCast('A' + drive);
    o[1] = ':';
    o[2] = '\\';
    o[3] = 0;
    return o;
}

pub fn PathIsPrefixW(prefix: ?[*:0]const u16, path: ?[*:0]const u16) callconv(cc) BOOL {
    const a = std.mem.span(prefix orelse return 0);
    const b = std.mem.span(path orelse return 0);
    if (a.len > b.len) return 0;
    for (a, b[0..a.len]) |x, y| if (w.upper(x) != w.upper(y)) return 0;
    return @intFromBool(a.len == b.len or sep(b[a.len]) or (a.len > 0 and sep(a[a.len - 1])));
}

pub fn PathIsSameRootW(x: ?[*:0]const u16, y: ?[*:0]const u16) callconv(cc) BOOL {
    const a = std.mem.span(x orelse return 0);
    const b = std.mem.span(y orelse return 0);
    const ra = rootLen(u16, a);
    if (ra == 0 or ra != rootLen(u16, b)) return 0;
    for (a[0..ra], b[0..ra]) |p, q| if (w.upper(p) != w.upper(q)) return 0;
    return 1;
}

// The common leading components' length (out: them)
pub fn PathCommonPrefixW(x: ?[*:0]const u16, y: ?[*:0]const u16, out: ?[*]u16) callconv(cc) i32 {
    const a = std.mem.span(x orelse return 0);
    const b = std.mem.span(y orelse return 0);
    var last: usize = 0;
    var i: usize = 0;
    while (i < a.len and i < b.len and w.upper(a[i]) == w.upper(b[i])) : (i += 1) {
        if (sep(a[i])) last = i;
    }
    if ((i == a.len or sep(a[i])) and (i == b.len or sep(b[i]))) last = i;
    if (last == 2 and a.len > 2 and a[1] == ':') last = 3;
    if (out) |o| {
        @memcpy(o[0..last], a[0..last]);
        o[last] = 0;
    }
    return @intCast(last);
}

// From's folder to "to": "..\" for each component left, then the rest
pub fn PathRelativePathToW(out: ?[*]u16, from: ?[*:0]const u16, from_attrs: u32, to: ?[*:0]const u16, _: u32) callconv(cc) BOOL {
    const o = out orelse return 0;
    var fb: [MAX_PATH]u16 = undefined;
    var f: []const u16 = std.mem.span(from orelse return 0);
    // a file: its folder:
    if (from_attrs & 0x10 == 0) {
        const at = fileNameAt(u16, f);
        f = f[0..if (at > 0) at - 1 else 0];
    }
    @memcpy(fb[0..f.len], f);
    fb[f.len] = 0;
    const t = std.mem.span(to orelse return 0);
    if (PathIsSameRootW(@ptrCast(&fb), to) == 0 and !(f.len >= 2 and t.len >= 2 and w.upper(f[0]) == w.upper(t[0]) and f[1] == ':' and t[1] == ':')) return 0;
    var common: usize = 0;
    var i: usize = 0;
    while (i < f.len and i < t.len and w.upper(f[i]) == w.upper(t[i])) : (i += 1) if (sep(f[i])) {
        common = i + 1;
    };
    if (i == f.len and (i == t.len or sep(t[i]))) common = @min(i + 1, t.len);
    var n: usize = 0;
    o[0] = '.';
    n = 1;
    var k = common;
    while (k < f.len) : (k += 1) if (sep(f[k]) or k == common) {
        if (n + 3 >= MAX_PATH) return 0;
        if (n == 1) {
            o[1] = '.';
            n = 2;
        } else {
            for ([_]u16{ '\\', '.', '.' }) |c| {
                o[n] = c;
                n += 1;
            }
        }
    };
    const rest = t[@min(common, t.len)..];
    if (rest.len > 0) {
        if (n + 1 + rest.len >= MAX_PATH) return 0;
        o[n] = '\\';
        n += 1;
        @memcpy(o[n..][0..rest.len], rest);
        n += rest.len;
    }
    o[n] = 0;
    return 1;
}

pub fn PathFindNextComponentW(p: ?[*:0]const u16) callconv(cc) ?[*:0]const u16 {
    const s = p orelse return null;
    if (s[0] == 0) return null;
    var i: usize = 0;
    while (s[i] != 0 and !sep(s[i])) i += 1;
    return if (s[i] == 0) s + i else s + i + 1;
}

pub fn PathRemoveBlanksW(p: ?[*:0]u16) callconv(cc) void {
    const s = p orelse return;
    const t = std.mem.trim(u16, std.mem.span(s), &[_]u16{ ' ', '\t' });
    std.mem.copyForwards(u16, s[0..t.len], t);
    s[t.len] = 0;
}

// Shortened to max characters with "..." in its middle
pub fn PathCompactPathExW(out: ?[*]u16, src: ?[*:0]const u16, max: u32, _: u32) callconv(cc) BOOL {
    const o = out orelse return 0;
    const s = std.mem.span(src orelse return 0);
    if (max == 0) return 0;
    if (s.len < max) {
        @memcpy(o[0..s.len], s);
        o[s.len] = 0;
        return 1;
    }
    if (max < 5) {
        o[0] = 0;
        return 0;
    }
    const keep = max - 4;
    const head = keep / 2;
    const tail = keep - head;
    @memcpy(o[0..head], s[0..head]);
    for (0..3) |k| o[head + k] = '.';
    @memcpy(o[head + 3 ..][0..tail], s[s.len - tail ..]);
    o[head + 3 + tail] = 0;
    return 1;
}

// file:///C:/x/y -> C:\x\y (%xx decoded)
pub fn PathCreateFromUrlW(url: ?[*:0]const u16, out: ?[*]u16, n: ?*u32, _: u32) callconv(cc) i32 {
    const u = std.mem.span(url orelse return @bitCast(@as(u32, 0x80070057)));
    const o = out orelse return @bitCast(@as(u32, 0x80070057));
    const max = (n orelse return @bitCast(@as(u32, 0x80070057))).*;
    var rest = u;
    const prefix = [_]u16{ 'f', 'i', 'l', 'e', ':' };
    if (u.len < 5) return @bitCast(@as(u32, 0x80070057));
    for (prefix, u[0..5]) |p, c| if (w.lower(c) != p) return @bitCast(@as(u32, 0x80070057));
    rest = u[5..];
    while (rest.len > 0 and rest[0] == '/') rest = rest[1..];
    var k: usize = 0;
    var i: usize = 0;
    while (i < rest.len) : (i += 1) {
        // HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER):
        if (k + 1 >= max) return @bitCast(@as(u32, 0x8007007A));
        var c = rest[i];
        if (c == '%' and i + 2 < rest.len) {
            const hi = std.fmt.charToDigit(@intCast(rest[i + 1] & 0x7F), 16) catch 0;
            const lo = std.fmt.charToDigit(@intCast(rest[i + 2] & 0x7F), 16) catch 0;
            c = hi * 16 + lo;
            i += 2;
        }
        o[k] = if (c == '/') '\\' else c;
        k += 1;
    }
    o[k] = 0;
    n.?.* = @intCast(k);
    return 0;
}

pub fn UrlCreateFromPathW(path: ?[*:0]const u16, out: ?[*]u16, n: ?*u32, _: u32) callconv(cc) i32 {
    const p = std.mem.span(path orelse return @bitCast(@as(u32, 0x80070057)));
    const o = out orelse return @bitCast(@as(u32, 0x80070057));
    const max = (n orelse return @bitCast(@as(u32, 0x80070057))).*;
    const prefix = [_]u16{ 'f', 'i', 'l', 'e', ':', '/', '/', '/' };
    // what a URL can't hold as it is: %XX, as Windows ("a%20b")
    const unsafe = struct {
        fn f(c: u16) bool {
            return c < 0x20 or std.mem.indexOfScalar(u16, &[_]u16{ ' ', '%', '#', '"', '<', '>', '^', '`', '{', '|', '}' }, c) != null;
        }
    }.f;
    var need: usize = prefix.len;
    for (p) |c| need += if (unsafe(c)) 3 else 1;
    if (need + 1 > max) {
        n.?.* = @intCast(need + 1);
        return @bitCast(@as(u32, 0x80004003)); // E_POINTER
    }
    @memcpy(o[0..prefix.len], &prefix);
    var k: usize = prefix.len;
    for (p) |c| {
        if (unsafe(c)) {
            const hex = "0123456789ABCDEF";
            o[k] = '%';
            o[k + 1] = hex[c >> 4 & 15];
            o[k + 2] = hex[c & 15];
            k += 3;
        } else {
            o[k] = if (c == '\\') '/' else c;
            k += 1;
        }
    }
    o[k] = 0;
    n.?.* = @intCast(k);
    return 0;
}

// The current folder, then the boot drive's \APPS
pub fn PathFindOnPathW(p: ?[*:0]u16, _: ?*const anyopaque) callconv(cc) BOOL {
    const s = p orelse return 0;
    if (exists(u16, s) != null) return 1;
    var buf: [MAX_PATH]u8 = undefined;
    const name = w.fromWide(s, -1, &buf);
    var db: [8]u8 = undefined;
    const d = zdos.getVar("SYSTEMDRIVE", &db) orelse "C:";
    var pb: [MAX_PATH + 16]u8 = undefined;
    const full = std.fmt.bufPrint(&pb, "{c}:\\APPS\\{s}", .{ if (d.len > 0) d[0] else 'C', name }) catch return 0;
    _ = zdos.stat(full) catch return 0;
    const k = w.toWide(full, s[0 .. MAX_PATH - 1]);
    s[k] = 0;
    return 1;
}
