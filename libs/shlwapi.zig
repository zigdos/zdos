// SHLWAPI.ZDL: Win32's shell helpers (shlwapi's, SHCORE's DPI calls).
// One copy per program.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const Api = zdos.shlwapi_api.Api;
const paths = @import("shlwapi/paths.zig");
const strings = @import("shlwapi/strings.zig");
const wnsprintf = @import("shlwapi/wnsprintf.zig");
const urls = @import("shlwapi/urls.zig");
const streams = @import("shlwapi/streams.zig");

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("shlwapi/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

pub const cc = w.cc;
const BOOL = w.BOOL;
const UINT = w.UINT;
const HR = i32;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(20000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| {
        const M = for (.{ @This(), paths, strings, wnsprintf, urls, streams }) |m| {
            if (@hasDecl(m, f.name)) break m;
        } else @compileError("no " ++ f.name);
        @field(t, f.name) = &@field(M, f.name);
    }
    break :blk t;
};

pub const E_FAIL = w.E_FAIL;
pub const E_INVALIDARG = w.E_INVALIDARG;
pub const E_OUTOFMEMORY = w.E_OUTOFMEMORY;
const E_NOTIMPL = w.E_NOTIMPL;
const E_NOINTERFACE = w.E_NOINTERFACE;
const E_POINTER = w.E_POINTER;

// THE LIBRARIES BELOW, on first use

var kernel: ?*const zdos.kernel_api.Api = null;
var ole: ?*const zdos.ole_api.Api = null;
var advapi: ?*const zdos.advapi_api.Api = null;
var user: ?*const zdos.user_api.Api = null;

pub fn K() ?*const zdos.kernel_api.Api {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch null;
    return kernel;
}

pub fn O() ?*const zdos.ole_api.Api {
    if (ole == null) ole = zdos.library(zdos.ole_api.Api, "OLE") catch null;
    return ole;
}

fn A() ?*const zdos.advapi_api.Api {
    if (advapi == null) advapi = zdos.library(zdos.advapi_api.Api, "ADVAPI") catch null;
    return advapi;
}

fn U() ?*const zdos.user_api.Api {
    if (user == null) user = zdos.library(zdos.user_api.Api, "USER") catch null;
    return user;
}

// THE REGISTRY IN ONE CALL

const HKEY = zdos.advapi_api.HKEY;
const KEY_READ = 0x20019;
const KEY_WRITE = 0x20006;
const ERROR_SUCCESS = 0;
const ERROR_FILE_NOT_FOUND = 2;

fn SHGetValueW(root: HKEY, sub: ?[*:0]const u16, value: ?[*:0]const u16, kind: ?*u32, data: ?*anyopaque, size: ?*u32) callconv(cc) i32 {
    const a = A() orelse return ERROR_FILE_NOT_FOUND;
    var key: HKEY = 0;
    const r = a.RegOpenKeyExW(root, sub, 0, KEY_READ, &key);
    if (r != ERROR_SUCCESS) return r;
    defer _ = a.RegCloseKey(key);
    return a.RegQueryValueExW(key, value, null, kind, @ptrCast(data), size);
}

fn SHGetValueA(root: HKEY, sub: ?[*:0]const u8, value: ?[*:0]const u8, kind: ?*u32, data: ?*anyopaque, size: ?*u32) callconv(cc) i32 {
    const a = A() orelse return ERROR_FILE_NOT_FOUND;
    var key: HKEY = 0;
    const r = a.RegOpenKeyExA(root, sub, 0, KEY_READ, &key);
    if (r != ERROR_SUCCESS) return r;
    defer _ = a.RegCloseKey(key);
    return a.RegQueryValueExA(key, value, null, kind, @ptrCast(data), size);
}

fn SHSetValueW(root: HKEY, sub: ?[*:0]const u16, value: ?[*:0]const u16, kind: u32, data: ?*const anyopaque, size: u32) callconv(cc) i32 {
    const a = A() orelse return ERROR_FILE_NOT_FOUND;
    var key: HKEY = 0;
    const r = a.RegCreateKeyExW(root, sub, 0, null, 0, KEY_WRITE, null, &key, null);
    if (r != ERROR_SUCCESS) return r;
    defer _ = a.RegCloseKey(key);
    return a.RegSetValueExW(key, value, 0, kind, @ptrCast(data), size);
}

fn SHDeleteKeyW(root: HKEY, sub: ?[*:0]const u16) callconv(cc) i32 {
    const a = A() orelse return ERROR_FILE_NOT_FOUND;
    return a.RegDeleteTreeW(root, sub);
}

fn SHDeleteValueW(root: HKEY, sub: ?[*:0]const u16, value: ?[*:0]const u16) callconv(cc) i32 {
    const a = A() orelse return ERROR_FILE_NOT_FOUND;
    var key: HKEY = 0;
    const r = a.RegOpenKeyExW(root, sub, 0, KEY_WRITE, &key);
    if (r != ERROR_SUCCESS) return r;
    defer _ = a.RegCloseKey(key);
    return a.RegDeleteValueW(key, value);
}

fn SHQueryValueExW(key: HKEY, value: ?[*:0]const u16, reserved: ?*u32, kind: ?*u32, data: ?*anyopaque, size: ?*u32) callconv(cc) i32 {
    const a = A() orelse return ERROR_FILE_NOT_FOUND;
    return a.RegQueryValueExW(key, value, reserved, kind, @ptrCast(data), size);
}

fn SHRegGetValueW(root: HKEY, sub: ?[*:0]const u16, value: ?[*:0]const u16, flags: u32, kind: ?*u32, data: ?*anyopaque, size: ?*u32) callconv(cc) i32 {
    const a = A() orelse return ERROR_FILE_NOT_FOUND;
    return a.RegGetValueW(root, sub, value, flags, kind, data, size);
}

// WHAT WINDOWS THIS IS LIKE: an NT, XP or later, a workstation

fn IsOS(os: u32) callconv(cc) BOOL {
    return switch (os) {
        // NT, NT4+, 2000+, 2000 Pro, XP+, Professional, fast user
        // switching, the welcome screen:
        1, 3, 7, 8, 18, 20, 26, 27 => 1,
        else => 0,
    };
}

// FILE ASSOCIATIONS (the registry's, as ShellExecute reads them)

const ASSOCSTR_COMMAND = 1;
const ASSOCSTR_EXECUTABLE = 2;
const ASSOCSTR_FRIENDLYDOCNAME = 3;
const ASSOCSTR_FRIENDLYAPPNAME = 4;
const ASSOCSTR_DEFAULTICON = 15;
const S_FALSE = w.S_FALSE;
const E_NO_ASSOCIATION: HR = @bitCast(@as(u32, 0x80070483));

fn AssocQueryStringW(_: u32, what: u32, assoc: ?[*:0]const u16, _: ?[*:0]const u16, out: ?[*]u16, n: ?*u32) callconv(cc) HR {
    const nn = n orelse return E_INVALIDARG;
    var eb: [64]u8 = undefined;
    var ext = w.fromWide(assoc orelse return E_INVALIDARG, -1, &eb);
    if (ext.len > 0 and ext[0] == '.') ext = ext[1..];
    var cb: [600]u8 = undefined;
    const cmd = zdos.assoc.command(ext, &cb);
    var tb: [600]u8 = undefined;
    const text: []const u8 = switch (what) {
        ASSOCSTR_COMMAND => cmd orelse return E_NO_ASSOCIATION,
        ASSOCSTR_EXECUTABLE, ASSOCSTR_FRIENDLYAPPNAME => blk: {
            var pb: [300]u8 = undefined;
            var ab: [300]u8 = undefined;
            const line = zdos.assoc.split(cmd orelse return E_NO_ASSOCIATION, "", &pb, &ab) orelse return E_NO_ASSOCIATION;
            const t = if (what == ASSOCSTR_EXECUTABLE) line.program else std.fs.path.stem(line.program);
            @memcpy(tb[0..t.len], t);
            break :blk tb[0..t.len];
        },
        ASSOCSTR_FRIENDLYDOCNAME => blk: {
            var up: [32]u8 = undefined;
            const e = ext[0..@min(ext.len, up.len)];
            for (e, 0..) |c, i| up[i] = std.ascii.toUpper(c);
            break :blk std.fmt.bufPrint(&tb, "{s} File", .{up[0..e.len]}) catch return E_FAIL;
        },
        else => return E_NO_ASSOCIATION,
    };
    var wide: [600]u16 = undefined;
    const k = w.toWide(text, &wide);
    const o = out orelse {
        nn.* = @intCast(k + 1);
        return S_FALSE;
    };
    if (nn.* < k + 1) {
        nn.* = @intCast(k + 1);
        return E_POINTER;
    }
    @memcpy(o[0..k], wide[0..k]);
    o[k] = 0;
    nn.* = @intCast(k + 1);
    return 0;
}

// COLOURS: hue, luminance, saturation on Windows' 0..240 scale

const HLSMAX = 240;
const RGBMAX = 255;

fn ColorRGBToHLS(c: u32, hp: ?*u16, lp: ?*u16, sp: ?*u16) callconv(cc) void {
    const r: i32 = @intCast(c & 0xFF);
    const g: i32 = @intCast((c >> 8) & 0xFF);
    const b: i32 = @intCast((c >> 16) & 0xFF);
    const mx = @max(r, @max(g, b));
    const mn = @min(r, @min(g, b));
    const l = @divTrunc((mx + mn) * HLSMAX + RGBMAX, 2 * RGBMAX);
    var h: i32 = 0;
    var s: i32 = 0;
    if (mx != mn) {
        s = if (l <= HLSMAX / 2) @divTrunc((mx - mn) * HLSMAX + @divTrunc(mx + mn, 2), mx + mn) else @divTrunc((mx - mn) * HLSMAX + @divTrunc(2 * RGBMAX - mx - mn, 2), 2 * RGBMAX - mx - mn);
        const d = mx - mn;
        const rd = @divTrunc((mx - r) * (HLSMAX / 6) + @divTrunc(d, 2), d);
        const gd = @divTrunc((mx - g) * (HLSMAX / 6) + @divTrunc(d, 2), d);
        const bd = @divTrunc((mx - b) * (HLSMAX / 6) + @divTrunc(d, 2), d);
        h = if (r == mx) bd - gd else if (g == mx) HLSMAX / 3 + rd - bd else 2 * HLSMAX / 3 + gd - rd;
        if (h < 0) h += HLSMAX;
        if (h > HLSMAX) h -= HLSMAX;
    } else h = HLSMAX * 2 / 3;
    if (hp) |p| p.* = @intCast(h);
    if (lp) |p| p.* = @intCast(l);
    if (sp) |p| p.* = @intCast(s);
}

fn hueToRgb(n1: i32, n2: i32, hue_in: i32) i32 {
    var hue = hue_in;
    if (hue < 0) hue += HLSMAX;
    if (hue > HLSMAX) hue -= HLSMAX;
    if (hue < HLSMAX / 6) return n1 + @divTrunc((n2 - n1) * hue + HLSMAX / 12, HLSMAX / 6);
    if (hue < HLSMAX / 2) return n2;
    if (hue < HLSMAX * 2 / 3) return n1 + @divTrunc((n2 - n1) * (HLSMAX * 2 / 3 - hue) + HLSMAX / 12, HLSMAX / 6);
    return n1;
}

fn ColorHLSToRGB(h: u16, l: u16, s: u16) callconv(cc) u32 {
    var r: i32 = 0;
    var g: i32 = 0;
    var b: i32 = 0;
    if (s == 0) {
        r = @divTrunc(@as(i32, l) * RGBMAX, HLSMAX);
        g = r;
        b = r;
    } else {
        const n2: i32 = if (l <= HLSMAX / 2) @divTrunc(@as(i32, l) * (HLSMAX + s) + HLSMAX / 2, HLSMAX) else @as(i32, l) + s - @divTrunc(@as(i32, l) * s + HLSMAX / 2, HLSMAX);
        const n1: i32 = 2 * @as(i32, l) - n2;
        r = @divTrunc(hueToRgb(n1, n2, @as(i32, h) + HLSMAX / 3) * RGBMAX + HLSMAX / 2, HLSMAX);
        g = @divTrunc(hueToRgb(n1, n2, h) * RGBMAX + HLSMAX / 2, HLSMAX);
        b = @divTrunc(hueToRgb(n1, n2, @as(i32, h) - HLSMAX / 3) * RGBMAX + HLSMAX / 2, HLSMAX);
    }
    const cl = struct {
        fn f(v: i32) u32 {
            return @intCast(std.math.clamp(v, 0, 255));
        }
    }.f;
    return cl(r) | cl(g) << 8 | cl(b) << 16;
}

// Luminance up or down by n (thousandths with scale, else 240ths)
fn ColorAdjustLuma(c: u32, n: i32, scale: BOOL) callconv(cc) u32 {
    var h: u16 = 0;
    var l: u16 = 0;
    var s: u16 = 0;
    ColorRGBToHLS(c, &h, &l, &s);
    var nl: i32 = l;
    if (scale != 0) nl += @divTrunc(@as(i32, l) * n, 1000) else nl += n;
    return ColorHLSToRGB(h, @intCast(std.math.clamp(nl, 0, HLSMAX)), s);
}

// URLS

const URL_ESCAPE_SPACES_ONLY = 0x04000000;
const URL_ESCAPE_PERCENT = 0x00001000;
const URL_ESCAPE_SEGMENT_ONLY = 0x00002000;
const URL_UNESCAPE_INPLACE = 0x00100000;

fn unsafe(c: u16, flags: u32) bool {
    if (flags & URL_ESCAPE_SPACES_ONLY != 0) return c == ' ';
    if (c == '%') return flags & URL_ESCAPE_PERCENT != 0;
    return c <= ' ' or c >= 0x7F or std.mem.indexOfScalar(u8, "\"<>\\^`{|}", @intCast(c)) != null;
}

fn UrlEscapeW(url: ?[*:0]const u16, out: ?[*]u16, n: ?*u32, flags: u32) callconv(cc) HR {
    const s = std.mem.span(url orelse return E_INVALIDARG);
    const nn = n orelse return E_INVALIDARG;
    var buf: [2048]u16 = undefined;
    var k: usize = 0;
    // the query and fragment left as they are, as Windows (unless
    // the whole is one segment):
    var tail = false;
    for (s) |c| {
        if (k + 3 >= buf.len) return E_POINTER;
        if (flags & URL_ESCAPE_SEGMENT_ONLY == 0 and (c == '?' or c == '#')) tail = true;
        if (!tail and unsafe(c, flags) and c < 0x100) {
            const hex = "0123456789ABCDEF";
            buf[k] = '%';
            buf[k + 1] = hex[c >> 4];
            buf[k + 2] = hex[c & 15];
            k += 3;
        } else {
            buf[k] = c;
            k += 1;
        }
    }
    if (out == null or nn.* < k + 1) {
        nn.* = @intCast(k + 1);
        return E_POINTER;
    }
    @memcpy(out.?[0..k], buf[0..k]);
    out.?[k] = 0;
    nn.* = @intCast(k);
    return 0;
}

fn UrlUnescapeW(url: ?[*:0]u16, out: ?[*]u16, n: ?*u32, flags: u32) callconv(cc) HR {
    const s = url orelse return E_INVALIDARG;
    const t = std.mem.span(s);
    var buf: [2048]u16 = undefined;
    var k: usize = 0;
    var i: usize = 0;
    while (i < t.len and k < buf.len) : (i += 1) {
        if (t[i] == '%' and i + 2 < t.len and t[i + 1] < 128 and t[i + 2] < 128) {
            const hi = std.fmt.charToDigit(@intCast(t[i + 1]), 16) catch null;
            const lo = std.fmt.charToDigit(@intCast(t[i + 2]), 16) catch null;
            if (hi != null and lo != null) {
                buf[k] = hi.? * 16 + lo.?;
                k += 1;
                i += 2;
                continue;
            }
        }
        buf[k] = t[i];
        k += 1;
    }
    const dst: [*]u16 = if (flags & URL_UNESCAPE_INPLACE != 0) s else out orelse return E_INVALIDARG;
    if (flags & URL_UNESCAPE_INPLACE == 0) {
        const nn = n orelse return E_INVALIDARG;
        if (nn.* < k + 1) {
            nn.* = @intCast(k + 1);
            return E_POINTER;
        }
        nn.* = @intCast(k);
    }
    @memcpy(dst[0..k], buf[0..k]);
    dst[k] = 0;
    return 0;
}

const URLIS_URL = 0;
const URLIS_FILEURL = 3;

fn UrlIsW(url: ?[*:0]const u16, kind: u32) callconv(cc) BOOL {
    const s = url orelse return 0;
    return switch (kind) {
        URLIS_URL => paths.PathIsURLW(s),
        URLIS_FILEURL => blk: {
            const t = std.mem.span(s);
            if (t.len < 5) break :blk 0;
            for ("file:", t[0..5]) |p, c| if (w.lower(c) != p) break :blk 0;
            break :blk 1;
        },
        else => 0,
    };
}

// COM: an object's interfaces from a table of IIDs and offsets

const GUID = zdos.shlwapi_api.GUID;
const QITAB = zdos.shlwapi_api.QITAB;
const IID_IUnknown = GUID{ .Data1 = 0, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };

fn QISearch(this: ?*anyopaque, table: ?[*]const QITAB, riid: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HR {
    const o = out orelse return E_POINTER;
    o.* = null;
    const base = @intFromPtr(this orelse return E_POINTER);
    const t = table orelse return E_NOINTERFACE;
    const want = riid orelse return E_POINTER;
    var i: usize = 0;
    while (t[i].piid) |id| : (i += 1) {
        if (std.meta.eql(id.*, want.*)) {
            o.* = @ptrFromInt(base + t[i].dwOffset);
            break;
        }
    }
    if (o.* == null and std.meta.eql(want.*, IID_IUnknown) and t[0].piid != null) o.* = @ptrFromInt(base + t[0].dwOffset);
    const p = o.* orelse return E_NOINTERFACE;
    // AddRef: the vtable's second slot:
    const vt: *const [*]const usize = @ptrCast(@alignCast(p));
    const add_ref: *const fn (*anyopaque) callconv(cc) u32 = @ptrFromInt(vt.*[1]);
    _ = add_ref(p);
    return 0;
}

// THE REST

fn SHAutoComplete(_: w.HWND, _: u32) callconv(cc) HR {
    return 0;
}

// "@file,-id" strings (in other files' resources): not read here;
// a plain string comes back as it is
fn SHLoadIndirectString(src: ?[*:0]const u16, out: ?[*]u16, n: u32, _: ?*anyopaque) callconv(cc) HR {
    const s = std.mem.span(src orelse return E_INVALIDARG);
    const o = out orelse return E_INVALIDARG;
    if (s.len > 0 and s[0] == '@') return E_FAIL;
    if (n == 0) return E_INVALIDARG;
    const k = @min(s.len, n - 1);
    @memcpy(o[0..k], s[0..k]);
    o[k] = 0;
    return 0;
}

fn GetMenuPosFromID(menu: w.HANDLE, id: UINT) callconv(cc) i32 {
    const u = U() orelse return -1;
    const n = u.GetMenuItemCount(menu);
    var i: i32 = 0;
    while (i < n) : (i += 1) if (u.GetMenuItemID(menu, i) == id) return i;
    return -1;
}

// Pearson hashing, with a table of its own (not Windows')
fn HashData(data: ?[*]const u8, n: u32, out: ?[*]u8, nout: u32) callconv(cc) HR {
    const d = data orelse return E_INVALIDARG;
    const o = out orelse return E_INVALIDARG;
    if (nout == 0 or nout > 256) return E_INVALIDARG;
    var table: [256]u8 = undefined;
    for (&table, 0..) |*t, i| t.* = @intCast((i * 167 + 13) & 0xFF);
    for (0..nout) |i| o[i] = @intCast(i);
    for (0..nout) |i| {
        var h = o[i];
        for (d[0..n]) |b| h = table[h ^ b];
        o[i] = h;
    }
    return 0;
}

fn PathIsDirectoryEmptyW(p: ?[*:0]const u16) callconv(cc) BOOL {
    var buf: [600]u8 = undefined;
    const path = w.fromWide(p orelse return 0, -1, &buf);
    const d = zdos.openDir(path) catch return 0;
    defer d.close();
    var e: zdos.DirEntry = undefined;
    while (d.next(&e) catch false) {
        const n = e.name();
        if (!std.mem.eql(u8, n, ".") and !std.mem.eql(u8, n, "..")) return 0;
    }
    return 1;
}

// DPI PER MONITOR (SHCORE's): one monitor, the screen's DPI; the
// program's awareness is its file's (ZDOS's program flags), fixed
// at start (set again: E_ACCESSDENIED, as Windows once set)

const S_OK = w.S_OK;
const E_ACCESSDENIED: HR = @bitCast(@as(u32, 0x80070005));

fn GetDpiForMonitor(_: usize, _: u32, x: ?*UINT, y: ?*UINT) callconv(cc) HR {
    const ox = x orelse return E_INVALIDARG;
    const oy = y orelse return E_INVALIDARG;
    const dpi: UINT = if (U()) |u| u.GetDpiForSystem() else 96;
    ox.* = dpi;
    oy.* = dpi;
    return S_OK;
}

fn awareness() u32 {
    var pb: [300]u8 = undefined;
    const f = zdos.open(zdos.programPath(&pb), .read) catch return 1;
    defer f.close();
    var h: [16]u8 = undefined;
    if ((f.read(&h) catch 0) < 16) return 1;
    const flags: zdos.ProgramFlags = @bitCast(std.mem.readInt(u32, h[12..16], .little));
    // PROCESS_DPI_UNAWARE, PROCESS_SYSTEM_DPI_AWARE:
    return if (flags.dpi == .unaware) 0 else 1;
}

fn SetProcessDpiAwareness(v: u32) callconv(cc) HR {
    return if (v == awareness()) S_OK else E_ACCESSDENIED;
}

fn GetProcessDpiAwareness(_: usize, out: ?*u32) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = awareness();
    return S_OK;
}

// The scale in percent: 100, 125, 150 ... (Windows' steps nearest)
fn GetScaleFactorForMonitor(_: usize, out: ?*u32) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    const dpi: u32 = if (U()) |u| u.GetDpiForSystem() else 96;
    const pct = dpi * 100 / 96;
    const steps = [_]u32{ 100, 120, 125, 140, 150, 160, 175, 180, 200, 225, 250, 300, 350, 400, 450, 500 };
    var best: u32 = 100;
    for (steps) |st| if (@abs(@as(i64, st) - pct) < @abs(@as(i64, best) - pct)) {
        best = st;
    };
    o.* = best;
    return S_OK;
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
