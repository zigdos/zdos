// THE FILE DIALOGS (GetOpenFileName, GetSaveFileName): SHELL.ZDL's
// chooser given the OPENFILENAME's types, folder, name, title,
// default extension and checks; the result into lpstrFile,
// nFileOffset, nFileExtension, lpstrFileTitle and nFilterIndex.
// One file even with OFN_ALLOWMULTISELECT; no hooks or templates.
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const cc = w.cc;
const GUID = zdos.shell_api.GUID;
const HR = i32;
const P = ?*anyopaque;
const CW = ?[*:0]const u16;

const max = 600;

fn OFN(comptime T: type) type {
    return extern struct {
        lStructSize: u32,
        hwndOwner: w.HWND,
        hInstance: w.HANDLE,
        lpstrFilter: ?[*]const T,
        lpstrCustomFilter: ?[*]T,
        nMaxCustFilter: u32,
        nFilterIndex: u32,
        lpstrFile: ?[*]T,
        nMaxFile: u32,
        lpstrFileTitle: ?[*]T,
        nMaxFileTitle: u32,
        lpstrInitialDir: ?[*:0]const T,
        lpstrTitle: ?[*:0]const T,
        Flags: u32,
        nFileOffset: u16,
        nFileExtension: u16,
        lpstrDefExt: ?[*:0]const T,
        lCustData: w.LPARAM,
        lpfnHook: P,
        lpTemplateName: ?[*:0]const T,
    };
}

const OFN_OVERWRITEPROMPT = 0x2;
const OFN_NOCHANGEDIR = 0x8;
const OFN_PATHMUSTEXIST = 0x800;
const OFN_FILEMUSTEXIST = 0x1000;
const OFN_CREATEPROMPT = 0x2000;
const FOS_FORCEFILESYSTEM = 0x40;
const FNERR_BUFFERTOOSMALL = 0x3003;
const CDERR_INITIALIZATION = 0x0002;
const SIGDN_FILESYSPATH: u32 = 0x80058000;

pub var last_error: u32 = 0;

const guid = w.guid;
const ole_tail = [8]u8{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 };
const IID_IClassFactory = guid(1, 0, 0, ole_tail);
const IID_IFileDialog = guid(0x42f85136, 0xdb7e, 0x439c, .{ 0x85, 0xf1, 0xe4, 0x07, 0x5d, 0x13, 0x5f, 0xc8 });
const IID_IShellItem = guid(0x43826d1e, 0xe718, 0x42ee, .{ 0xbc, 0x55, 0xa1, 0xe2, 0x61, 0xc3, 0x7b, 0xfe });
const CLSID_FileOpenDialog = guid(0xDC1C5A9C, 0xE88A, 0x4dde, .{ 0xA5, 0xA1, 0x60, 0xF8, 0x2A, 0x20, 0xAE, 0xF7 });
const CLSID_FileSaveDialog = guid(0xC0B4E2F3, 0xBA21, 0x4773, .{ 0x8D, 0xBA, 0x33, 0x5E, 0xC9, 0x46, 0xEB, 0x8B });

// THE SHELL'S OBJECTS, as far as used here

const Factory = extern struct { vtbl: *const extern struct {
    QueryInterface: P,
    AddRef: P,
    Release: *const fn (*Factory) callconv(cc) u32,
    CreateInstance: *const fn (*Factory, P, *const GUID, *P) callconv(cc) HR,
} };

const Item = extern struct { vtbl: *const extern struct {
    QueryInterface: P,
    AddRef: P,
    Release: *const fn (*Item) callconv(cc) u32,
    BindToHandler: P,
    GetParent: P,
    GetDisplayName: *const fn (*Item, u32, *?[*:0]u16) callconv(cc) HR,
} };

const FILTERSPEC = extern struct { name: CW, spec: CW };

const Dialog = extern struct { vtbl: *const extern struct {
    QueryInterface: P,
    AddRef: P,
    Release: *const fn (*Dialog) callconv(cc) u32,
    Show: *const fn (*Dialog, w.HWND) callconv(cc) HR,
    SetFileTypes: *const fn (*Dialog, u32, [*]const FILTERSPEC) callconv(cc) HR,
    SetFileTypeIndex: *const fn (*Dialog, u32) callconv(cc) HR,
    GetFileTypeIndex: *const fn (*Dialog, *u32) callconv(cc) HR,
    Advise: P,
    Unadvise: P,
    SetOptions: *const fn (*Dialog, u32) callconv(cc) HR,
    GetOptions: P,
    SetDefaultFolder: P,
    SetFolder: *const fn (*Dialog, *Item) callconv(cc) HR,
    GetFolder: P,
    GetCurrentSelection: P,
    SetFileName: *const fn (*Dialog, CW) callconv(cc) HR,
    GetFileName: P,
    SetTitle: *const fn (*Dialog, CW) callconv(cc) HR,
    SetOkButtonLabel: P,
    SetFileNameLabel: P,
    GetResult: *const fn (*Dialog, *?*Item) callconv(cc) HR,
    AddPlace: P,
    SetDefaultExtension: *const fn (*Dialog, CW) callconv(cc) HR,
} };

var shell: ?*const zdos.shell_api.Api = null;
var ole: ?*const zdos.ole_api.Api = null;

fn newDialog(save: bool) ?*Dialog {
    if (shell == null) shell = zdos.library(zdos.shell_api.Api, "SHELL") catch return null;
    var f: P = null;
    if (shell.?.DllGetClassObject(if (save) &CLSID_FileSaveDialog else &CLSID_FileOpenDialog, &IID_IClassFactory, &f) != 0) return null;
    const factory: *Factory = @ptrCast(@alignCast(f orelse return null));
    defer _ = factory.vtbl.Release(factory);
    var d: P = null;
    if (factory.vtbl.CreateInstance(factory, null, &IID_IFileDialog, &d) != 0) return null;
    return @ptrCast(@alignCast(d orelse return null));
}

// STRINGS: the program's (UTF-16, or UTF-8 for the A forms) as UTF-16

fn len(comptime T: type, p: [*]const T) usize {
    var n: usize = 0;
    while (p[n] != 0) n += 1;
    return n;
}

fn wideOf(comptime T: type, p: [*]const T, n: usize, buf: []u16) [:0]const u16 {
    const k = if (T == u16) blk: {
        const c = @min(n, buf.len - 1);
        @memcpy(buf[0..c], p[0..c]);
        break :blk c;
    } else w.toWide(p[0..n], buf[0 .. buf.len - 1]);
    buf[k] = 0;
    return buf[0..k :0];
}

// The types: lpstrFilter's pairs (a name, its patterns), two NULs last
const Types = struct {
    specs: [32]FILTERSPEC = undefined,
    text: [4096]u16 = undefined,
    count: u32 = 0,
};

fn readTypes(comptime T: type, filter: ?[*]const T, t: *Types) void {
    const f = filter orelse return;
    var at: usize = 0;
    var used: usize = 0;
    while (t.count < t.specs.len and f[at] != 0) {
        var pair: [2]CW = undefined;
        for (&pair, 0..) |*part, k| {
            // a name without its patterns ends the list:
            if (k == 1 and f[at] == 0) return;
            const n = len(T, f + at);
            if (used + n + 1 > t.text.len) return;
            const s = wideOf(T, f + at, n, t.text[used..]);
            part.* = s.ptr;
            used += s.len + 1;
            at += n + 1;
            // *.exe: *.app too (Windows' programs are .APP here):
            if (k == 1 and has(s, ".exe") and !has(s, ".app") and used + 6 <= t.text.len) {
                used -= 1;
                for (std.unicode.utf8ToUtf16LeStringLiteral(";*.app")) |ch| {
                    t.text[used] = ch;
                    used += 1;
                }
                t.text[used] = 0;
                used += 1;
            }
        }
        t.specs[t.count] = .{ .name = pair[0], .spec = pair[1] };
        t.count += 1;
    }
}

// ASCII text in s, case ignored
fn has(s: []const u16, text: []const u8) bool {
    if (s.len < text.len) return false;
    var i: usize = 0;
    outer: while (i + text.len <= s.len) : (i += 1) {
        for (text, 0..) |ch, k| {
            const c = s[i + k];
            if (c > 0x7F or std.ascii.toLower(@intCast(c)) != ch) continue :outer;
        }
        return true;
    }
    return false;
}

fn lastIndex(s: []const u16, ch: u16) ?usize {
    var i = s.len;
    while (i > 0) {
        i -= 1;
        if (s[i] == ch) return i;
    }
    return null;
}

fn run(comptime T: type, o: *OFN(T), save: bool) w.BOOL {
    last_error = 0;
    const d = newDialog(save) orelse {
        last_error = CDERR_INITIALIZATION;
        return 0;
    };
    defer _ = d.vtbl.Release(d);
    const v = d.vtbl;
    var types: Types = .{};
    readTypes(T, o.lpstrFilter, &types);
    if (types.count > 0) {
        _ = v.SetFileTypes(d, types.count, &types.specs);
        _ = v.SetFileTypeIndex(d, @max(o.nFilterIndex, 1));
    }
    const keep = OFN_OVERWRITEPROMPT | OFN_NOCHANGEDIR | OFN_PATHMUSTEXIST | OFN_FILEMUSTEXIST | OFN_CREATEPROMPT;
    _ = v.SetOptions(d, FOS_FORCEFILESYSTEM | (o.Flags & keep));
    var buf: [max + 1]u16 = undefined;
    if (o.lpstrTitle) |t| _ = v.SetTitle(d, wideOf(T, t, len(T, t), &buf).ptr);
    if (o.lpstrDefExt) |e| _ = v.SetDefaultExtension(d, wideOf(T, e, len(T, e), &buf).ptr);
    // the folder: lpstrFile's own, else lpstrInitialDir; its name:
    var dir: []const u16 = &.{};
    var name: []const u16 = &.{};
    var fbuf: [max + 1]u16 = undefined;
    if (o.lpstrFile) |f| {
        const full = wideOf(T, f, @min(len(T, f), o.nMaxFile), &fbuf);
        if (lastIndex(full, '\\') orelse lastIndex(full, '/')) |k| {
            dir = full[0..if (k == 2 and full[1] == ':') 3 else k];
            name = full[k + 1 ..];
        } else name = full;
    }
    var dbuf: [max + 1]u16 = undefined;
    if (dir.len == 0) if (o.lpstrInitialDir) |i| {
        dir = wideOf(T, i, len(T, i), &dbuf);
    };
    if (dir.len > 0) {
        var db: [max + 1]u16 = undefined;
        const k = @min(dir.len, max);
        @memcpy(db[0..k], dir[0..k]);
        db[k] = 0;
        var it: P = null;
        if (shell.?.SHCreateItemFromParsingName(@ptrCast(&db), null, &IID_IShellItem, &it) == 0) if (it) |p| {
            const item: *Item = @ptrCast(@alignCast(p));
            _ = v.SetFolder(d, item);
            _ = item.vtbl.Release(item);
        };
    }
    if (name.len > 0) {
        var nb: [max + 1]u16 = undefined;
        @memcpy(nb[0..name.len], name);
        nb[name.len] = 0;
        _ = v.SetFileName(d, @ptrCast(&nb));
    }
    if (v.Show(d, o.hwndOwner) != 0) return 0;
    var got: ?*Item = null;
    if (v.GetResult(d, &got) != 0) return 0;
    const item = got orelse return 0;
    defer _ = item.vtbl.Release(item);
    var path: ?[*:0]u16 = null;
    if (item.vtbl.GetDisplayName(item, SIGDN_FILESYSPATH, &path) != 0) return 0;
    const pw = path orelse return 0;
    defer {
        if (ole == null) ole = zdos.library(zdos.ole_api.Api, "OLE") catch null;
        if (ole) |x| x.CoTaskMemFree(pw);
    }
    var index: u32 = 0;
    if (v.GetFileTypeIndex(d, &index) == 0 and index > 0) o.nFilterIndex = index;
    return give(T, o, pw[0..w.wideLen(pw)]);
}

// The path into lpstrFile (two NULs: as a list of one), its name and
// extension's places
fn give(comptime T: type, o: *OFN(T), path: []const u16) w.BOOL {
    var ub: [max * 3 + 1]u8 = undefined;
    const out: []const T = if (T == u16) path else w.fromWide(path.ptr, @intCast(path.len), &ub);
    const file = o.lpstrFile orelse return 0;
    if (out.len + 2 > o.nMaxFile) {
        last_error = FNERR_BUFFERTOOSMALL;
        // the size needed, in the first two bytes:
        if (o.nMaxFile >= 2 / @sizeOf(T)) @as(*align(1) u16, @ptrCast(file)).* = @intCast(@min(out.len + 2, 0xFFFF));
        return 0;
    }
    @memcpy(file[0..out.len], out);
    file[out.len] = 0;
    file[out.len + 1] = 0;
    var name_at: usize = 0;
    for (out, 0..) |ch, i| {
        if (ch == '\\' or ch == '/') name_at = i + 1;
    }
    o.nFileOffset = @intCast(name_at);
    o.nFileExtension = 0;
    var i = out.len;
    while (i > name_at) {
        i -= 1;
        if (out[i] == '.') {
            o.nFileExtension = @intCast(i + 1);
            break;
        }
    }
    if (o.lpstrFileTitle) |t| if (o.nMaxFileTitle > 0) {
        const n = @min(out.len - name_at, o.nMaxFileTitle - 1);
        @memcpy(t[0..n], out[name_at..][0..n]);
        t[n] = 0;
    };
    return 1;
}

pub fn GetOpenFileNameW(p: ?*anyopaque) callconv(cc) w.BOOL {
    return run(u16, @ptrCast(@alignCast(p orelse return 0)), false);
}

pub fn GetOpenFileNameA(p: ?*anyopaque) callconv(cc) w.BOOL {
    return run(u8, @ptrCast(@alignCast(p orelse return 0)), false);
}

pub fn GetSaveFileNameW(p: ?*anyopaque) callconv(cc) w.BOOL {
    return run(u16, @ptrCast(@alignCast(p orelse return 0)), true);
}

pub fn GetSaveFileNameA(p: ?*anyopaque) callconv(cc) w.BOOL {
    return run(u8, @ptrCast(@alignCast(p orelse return 0)), true);
}
