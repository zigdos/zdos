// THE FILE DIALOGS: Vista's COM dialogs (CLSID_FileOpenDialog,
// CLSID_FileSaveDialog, through OLE.ZDL's CoCreateInstance), the
// results as shell items (IShellItem, IShellItemArray).
// One selection only; events (Advise) aren't told; controls
// programs add (IFileDialogCustomize) are kept, not shown.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../shell.zig");
const folders = @import("folders.zig");
const places = @import("places.zig");
const taskbar = @import("taskbar.zig");
const w = zdos.win32;
const s = zdos.shell_api;
const cc = w.cc;
const GUID = s.GUID;
const HR = i32;
const UINT = w.UINT;
const HWND = w.HWND;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const P = ?*anyopaque;
const CW = ?[*:0]const u16;
const a = zdos.allocator;

const S_OK = w.S_OK;
const S_FALSE = w.S_FALSE;
const E_NOTIMPL = w.E_NOTIMPL;
const E_NOINTERFACE = w.E_NOINTERFACE;
const E_FAIL = w.E_FAIL;
const E_INVALIDARG = w.E_INVALIDARG;
const E_OUTOFMEMORY = w.E_OUTOFMEMORY;
// HRESULT_FROM_WIN32(ERROR_CANCELLED)
const CANCELLED: HR = @bitCast(@as(u32, 0x800704C7));
const NOT_FOUND: HR = @bitCast(@as(u32, 0x80070002));
const CLASS_E_CLASSNOTAVAILABLE = w.CLASS_E_CLASSNOTAVAILABLE;
const CLASS_E_NOAGGREGATION = w.CLASS_E_NOAGGREGATION;

const guid = w.guid;
const ole_tail = [8]u8{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 };
const IID_IUnknown = guid(0, 0, 0, ole_tail);
const IID_IClassFactory = guid(1, 0, 0, ole_tail);
const IID_IModalWindow = guid(0xb4db1657, 0x70d7, 0x485e, .{ 0x8e, 0x3e, 0x6f, 0xcb, 0x5a, 0x5c, 0x18, 0x02 });
const IID_IFileDialog = guid(0x42f85136, 0xdb7e, 0x439c, .{ 0x85, 0xf1, 0xe4, 0x07, 0x5d, 0x13, 0x5f, 0xc8 });
const IID_IFileOpenDialog = guid(0xd57c7288, 0xd4ad, 0x4768, .{ 0xbe, 0x02, 0x9d, 0x96, 0x95, 0x32, 0xd9, 0x60 });
const IID_IFileSaveDialog = guid(0x84bccd23, 0x5fde, 0x4cdb, .{ 0xae, 0xa4, 0xaf, 0x64, 0xb8, 0x3d, 0x78, 0xab });
const IID_IFileDialogCustomize = guid(0xe6fdd21a, 0x163f, 0x4975, .{ 0x9c, 0x8c, 0xa6, 0x9f, 0x1b, 0xa3, 0x70, 0x34 });
const IID_IShellItem = guid(0x43826d1e, 0xe718, 0x42ee, .{ 0xbc, 0x55, 0xa1, 0xe2, 0x61, 0xc3, 0x7b, 0xfe });
const IID_IShellItemArray = guid(0xb63ea76d, 0x1f85, 0x456f, .{ 0xa1, 0x9c, 0x48, 0x15, 0x9e, 0xfa, 0x85, 0x8b });
pub const CLSID_FileOpenDialog = guid(0xDC1C5A9C, 0xE88A, 0x4dde, .{ 0xA5, 0xA1, 0x60, 0xF8, 0x2A, 0x20, 0xAE, 0xF7 });
pub const CLSID_FileSaveDialog = guid(0xC0B4E2F3, 0xBA21, 0x4773, .{ 0x8D, 0xBA, 0x33, 0x5E, 0xC9, 0x46, 0xEB, 0x8B });

const same = w.sameGuid;

var user: ?*const zdos.user_api.Api = null;

fn U() ?*const zdos.user_api.Api {
    if (user == null) user = zdos.library(zdos.user_api.Api, "USER") catch null;
    return user;
}

// PATHS

const max = 600;

fn isDir(p: []const u8) bool {
    if (p.len >= 2 and p.len <= 3 and p[1] == ':') return true;
    const st = zdos.stat(p) catch return false;
    return st.is_dir;
}

fn exists(p: []const u8) bool {
    _ = zdos.stat(p) catch return false;
    return true;
}

fn baseName(p: []const u8) []const u8 {
    if (p.len <= 3 and p.len >= 2 and p[1] == ':') return p;
    const i = std.mem.lastIndexOfScalar(u8, p, '\\') orelse return p;
    return p[i + 1 ..];
}

fn parentOf(p: []const u8) []const u8 {
    const t = std.mem.trimRight(u8, p, "\\");
    const i = std.mem.lastIndexOfScalar(u8, t, '\\') orelse return "";
    return if (i <= 2) t[0 .. i + 1] else t[0..i];
}

// name in dir ("/" as "\"); a whole path ("C:...") as it is, "\..."
// on dir's drive
fn joined(buf: []u8, dir: []const u8, name: []const u8) ?[]const u8 {
    var nb: [max]u8 = undefined;
    if (name.len > nb.len) return null;
    for (name, 0..) |c, i| nb[i] = if (c == '/') '\\' else c;
    const n = nb[0..name.len];
    if (n.len >= 2 and n[1] == ':') return std.fmt.bufPrint(buf, "{s}", .{n}) catch null;
    if (n.len >= 1 and n[0] == '\\') return std.fmt.bufPrint(buf, "{s}{s}", .{ dir[0..@min(2, dir.len)], n }) catch null;
    const sep = if (dir.len > 0 and dir[dir.len - 1] == '\\') "" else "\\";
    return std.fmt.bufPrint(buf, "{s}{s}{s}", .{ dir, sep, n }) catch null;
}

// "a\..\b", "a\.\b" folded; no trailing \ but a drive's
fn tidied(buf: []u8, p: []const u8) []const u8 {
    var parts: [64][]const u8 = undefined;
    var n: usize = 0;
    var it = std.mem.tokenizeScalar(u8, p, '\\');
    var drive: []const u8 = "";
    if (p.len >= 2 and p[1] == ':') {
        drive = p[0..2];
        it.index = 2;
    }
    while (it.next()) |part| {
        if (std.mem.eql(u8, part, ".")) continue;
        if (std.mem.eql(u8, part, "..")) {
            if (n > 0) n -= 1;
            continue;
        }
        if (n < parts.len) {
            parts[n] = part;
            n += 1;
        }
    }
    var len: usize = 0;
    for (drive) |c| {
        buf[len] = c;
        len += 1;
    }
    if (n == 0) {
        buf[len] = '\\';
        return buf[0 .. len + 1];
    }
    for (parts[0..n]) |part| {
        if (len + 1 + part.len > buf.len) break;
        buf[len] = '\\';
        @memcpy(buf[len + 1 ..][0..part.len], part);
        len += 1 + part.len;
    }
    return buf[0..len];
}

// '*' and '?', case ignored
fn matches(pat: []const u8, name: []const u8) bool {
    if (pat.len == 0) return name.len == 0;
    if (pat[0] == '*') {
        var i: usize = 0;
        while (i <= name.len) : (i += 1) if (matches(pat[1..], name[i..])) return true;
        return false;
    }
    if (name.len == 0) return false;
    if (pat[0] != '?' and std.ascii.toLower(pat[0]) != std.ascii.toLower(name[0])) return false;
    return matches(pat[1..], name[1..]);
}

// One of "*.txt;*.log" ("*.*" and "*": all)
fn anyMatch(patterns: []const u8, name: []const u8) bool {
    if (patterns.len == 0) return true;
    var it = std.mem.tokenizeAny(u8, patterns, "; ");
    while (it.next()) |p| {
        if (std.mem.eql(u8, p, "*.*") or std.mem.eql(u8, p, "*")) return true;
        if (matches(p, name)) return true;
    }
    return false;
}

fn wideCopy(buf: []u8, p: CW) []const u8 {
    const x = p orelse return buf[0..0];
    return w.fromWide(x, -1, buf);
}

// A copy for the program to free (CoTaskMemFree)
fn taskString(text: []const u8, out: *?[*:0]u16) HR {
    var wide: [max + 1]u16 = undefined;
    const n = w.toWide(text, &wide);
    const ole = core.O() orelse return E_FAIL;
    const mem: [*]u16 = @ptrCast(@alignCast(ole.CoTaskMemAlloc((n + 1) * 2) orelse return E_OUTOFMEMORY));
    @memcpy(mem[0..n], wide[0..n]);
    mem[n] = 0;
    out.* = @ptrCast(mem);
    return S_OK;
}

// THE CHOOSER: a dialog built in memory, as browse.zig's

const ID_PATH = 101;
const ID_LIST = 102;
const ID_NAME = 103;
const ID_TYPE = 104;
const ID_NAME_LABEL = 105;
const ID_TYPE_LABEL = 106;
const ID_PLACES = 107;
const ID_UP = 108;
const IDOK = 1;
const IDCANCEL = 2;

const Filter = struct { name: [128]u8 = undefined, name_len: usize = 0, spec: [128]u8 = undefined, spec_len: usize = 0 };

const Choice = struct {
    save: bool,
    options: u32,
    title: [128]u8 = undefined,
    title_len: usize = 0,
    ok: [32]u8 = undefined,
    ok_len: usize = 0,
    dir: [max]u8 = undefined,
    dir_len: usize = 0,
    name: [max]u8 = undefined,
    name_len: usize = 0,
    ext: [16]u8 = undefined,
    ext_len: usize = 0,
    filters: [32]Filter = undefined,
    filter_count: usize = 0,
    filter_index: usize = 1, // from 1
    result: [max]u8 = undefined,
    result_len: usize = 0,
    checks: [8]Check = undefined, // IFileDialogCustomize's check buttons
    check_count: usize = 0,

    const Check = struct { id: u32, on: bool };

    fn check(c: *Choice, id: u32) ?*Check {
        for (c.checks[0..c.check_count]) |*k| if (k.id == id) return k;
        return null;
    }

    fn getDir(c: *const Choice) []const u8 {
        return c.dir[0..c.dir_len];
    }

    fn setDir(c: *Choice, p: []const u8) void {
        var b: [max]u8 = undefined;
        const t = tidied(&b, p);
        @memcpy(c.dir[0..t.len], t);
        c.dir_len = t.len;
    }

    fn setName(c: *Choice, n: []const u8) void {
        const k = @min(n.len, c.name.len);
        @memcpy(c.name[0..k], n[0..k]);
        c.name_len = k;
    }

    fn spec(c: *const Choice) []const u8 {
        if (c.filter_count == 0 or c.filter_index == 0) return "";
        const f = &c.filters[@min(c.filter_index, c.filter_count) - 1];
        return f.spec[0..f.spec_len];
    }

    fn pickFolders(c: *const Choice) bool {
        return c.options & 0x20 != 0; // FOS_PICKFOLDERS
    }
};

var current: ?*Choice = null;

const Template = struct {
    buf: [2048]u8 align(4) = undefined,
    len: usize = 0,

    fn align4(t: *Template) void {
        while (t.len % 4 != 0) t.u8_(0);
    }

    fn u8_(t: *Template, v: u8) void {
        t.buf[t.len] = v;
        t.len += 1;
    }

    fn u16_(t: *Template, v: u16) void {
        std.mem.writeInt(u16, t.buf[t.len..][0..2], v, .little);
        t.len += 2;
    }

    fn u32_(t: *Template, v: u32) void {
        std.mem.writeInt(u32, t.buf[t.len..][0..4], v, .little);
        t.len += 4;
    }

    fn str(t: *Template, text: []const u8) void {
        var wide: [130]u16 = undefined;
        const n = w.toWide(text[0..@min(text.len, 128)], &wide);
        for (wide[0..n]) |ch| t.u16_(ch);
        t.u16_(0);
    }

    // one of the built-in classes (0x80 button ... 0x85 combo box)
    fn item(t: *Template, style: u32, x: i16, y: i16, cx: i16, cy: i16, id: u16, class: u16, text: []const u8) void {
        t.align4();
        t.u32_(style | w.WS_CHILD | w.WS_VISIBLE);
        t.u32_(0);
        for ([_]i16{ x, y, cx, cy }) |v| t.u16_(@bitCast(v));
        t.u16_(id);
        t.u16_(0xFFFF);
        t.u16_(class);
        t.str(text);
        t.u16_(0);
    }
};

const DS_SETFONT = 0x40;
const DS_MODALFRAME = 0x80;
const WS_CAPTION = 0x00C00000;
const WS_SYSMENU = 0x00080000;
const WS_POPUP = 0x80000000;
const WS_TABSTOP = 0x00010000;
const WS_BORDER = 0x00800000;
const ES_AUTOHSCROLL = 0x80;
const BS_DEFPUSHBUTTON = 1;
const LBS_NOINTEGRALHEIGHT = 0x100;
const LBS_OWNERDRAWFIXED = 0x10;
const LBS_HASSTRINGS = 0x40;
const CBS_DROPDOWNLIST = 3;
const CB_ADDSTRING = 0x0143;
const CB_GETCURSEL = 0x0147;
const CB_SETCURSEL = 0x014E;
const CBN_SELCHANGE = 1;
const LBN_SELCHANGE = 1;

fn template(t: *Template, c: *const Choice) void {
    const folders_only = c.pickFolders();
    t.u32_(DS_SETFONT | DS_MODALFRAME | WS_POPUP | WS_CAPTION | WS_SYSMENU);
    t.u32_(0);
    t.u16_(if (folders_only) 8 else 10); // items
    // about as big as EXPLORER's own chooser:
    for ([_]i16{ 0, 0, 320, 207 }) |v| t.u16_(@bitCast(v));
    t.u16_(0); // no menu
    t.u16_(0); // the dialog class
    const title: []const u8 = if (c.title_len > 0) c.title[0..c.title_len] else if (folders_only) "Select Folder" else if (c.save) "Save As" else "Open";
    t.str(title);
    t.u16_(8);
    t.str("MS Shell Dlg");
    t.item(WS_TABSTOP, 7, 7, 16, 14, ID_UP, 0x80, "\u{2191}");
    t.item(ES_AUTOHSCROLL | WS_TABSTOP | WS_BORDER, 27, 7, 286, 14, ID_PATH, 0x81, "");
    // the places on the left (Home, Desktop, the drives: a panel, no
    // frame), the folder's items on the right:
    t.item(w.LBS_NOTIFY | LBS_NOINTEGRALHEIGHT | WS_TABSTOP, 7, 25, 64, 126, ID_PLACES, 0x83, "");
    t.item(w.LBS_NOTIFY | LBS_NOINTEGRALHEIGHT | LBS_OWNERDRAWFIXED | LBS_HASSTRINGS | w.WS_VSCROLL | WS_TABSTOP | WS_BORDER, 76, 25, 237, 126, ID_LIST, 0x83, "");
    t.item(0, 76, 157, 52, 10, ID_NAME_LABEL, 0x82, if (folders_only) "Folder:" else "File name:");
    t.item(ES_AUTOHSCROLL | WS_TABSTOP | WS_BORDER, 131, 155, 182, 14, ID_NAME, 0x81, "");
    if (!folders_only) {
        t.item(0, 76, 174, 52, 10, ID_TYPE_LABEL, 0x82, "Files of type:");
        t.item(CBS_DROPDOWNLIST | w.WS_VSCROLL | WS_TABSTOP, 131, 172, 182, 100, ID_TYPE, 0x85, "");
    }
    const ok: []const u8 = if (c.ok_len > 0) c.ok[0..c.ok_len] else if (folders_only) "Select" else if (c.save) "Save" else "Open";
    t.item(BS_DEFPUSHBUTTON | WS_TABSTOP, 209, 188, 50, 14, IDOK, 0x80, ok);
    t.item(WS_TABSTOP, 263, 188, 50, 14, IDCANCEL, 0x80, "Cancel");
}

fn setText(h: HWND, id: i32, text: []const u8) void {
    const u = U() orelse return;
    var wide: [max + 1]u16 = undefined;
    _ = w.toWide(text, &wide);
    _ = u.SetDlgItemTextW(h, id, @ptrCast(&wide));
}

fn getText(h: HWND, id: i32, buf: []u8) []const u8 {
    const u = U() orelse return buf[0..0];
    var wide: [max + 1]u16 = undefined;
    const n = u.GetDlgItemTextW(h, id, &wide, wide.len);
    return std.mem.trim(u8, w.fromWide(@ptrCast(&wide), @intCast(n), buf), " ");
}

fn addLine(h: HWND, text: []const u8) void {
    const u = U() orelse return;
    var wide: [300]u16 = undefined;
    _ = w.toWide(text, &wide);
    _ = u.SendDlgItemMessageW(h, ID_LIST, w.LB_ADDSTRING, 0, @bitCast(@intFromPtr(&wide)));
}

fn lineAt(h: HWND, i: usize, buf: []u8) ?[]const u8 {
    const u = U() orelse return null;
    var wide: [300]u16 = undefined;
    const n = u.SendDlgItemMessageW(h, ID_LIST, w.LB_GETTEXT, i, @bitCast(@intFromPtr(&wide)));
    if (n < 0) return null;
    return w.fromWide(@ptrCast(&wide), @intCast(n), buf);
}

// "..", the folders ("NAME\") and the files of the type, each by
// name (case ignored); the drives are among the places
fn byName(_: void, x: []const u8, y: []const u8) bool {
    return std.ascii.lessThanIgnoreCase(x, y);
}

fn fill(h: HWND, c: *Choice) void {
    const u = U() orelse return;
    _ = u.SendDlgItemMessageW(h, ID_LIST, w.LB_RESETCONTENT, 0, 0);
    setText(h, ID_PATH, c.getDir());
    places.mark(h, ID_PLACES, c.getDir());
    if (c.dir_len > 3) addLine(h, "..");
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const ar = arena.allocator();
    var dirs: std.ArrayListUnmanaged([]const u8) = .empty;
    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    if (zdos.openDir(c.getDir())) |d| {
        defer d.close();
        var e: zdos.DirEntry = undefined;
        while (d.next(&e) catch false) {
            const n = e.name();
            if (n.len == 0 or n[0] == '.') continue;
            if (e.is_dir) {
                dirs.append(ar, std.fmt.allocPrint(ar, "{s}\\", .{n}) catch continue) catch continue;
            } else if (!c.pickFolders() and anyMatch(c.spec(), n)) {
                names.append(ar, ar.dupe(u8, n) catch continue) catch continue;
            }
        }
    } else |_| {}
    std.mem.sort([]const u8, dirs.items, {}, byName);
    std.mem.sort([]const u8, names.items, {}, byName);
    for (dirs.items) |n| addLine(h, n);
    for (names.items) |n| addLine(h, n);
}

// Into a line: "..", a folder, a drive
fn enter(h: HWND, c: *Choice, line: []const u8) void {
    var nb: [max]u8 = undefined;
    if (std.mem.eql(u8, line, "..")) {
        c.setDir(parentOf(c.getDir()));
    } else if (line.len == 3 and line[1] == ':') {
        c.setDir(line);
    } else {
        c.setDir(joined(&nb, c.getDir(), std.mem.trimRight(u8, line, "\\")) orelse return);
    }
    fill(h, c);
    // picking a folder: the one now shown:
    if (c.pickFolders()) setText(h, ID_NAME, c.getDir());
}

fn isFolderLine(line: []const u8) bool {
    return std.mem.eql(u8, line, "..") or std.mem.endsWith(u8, line, "\\");
}

fn ask(h: HWND, text: []const u8, question: bool) bool {
    const u = U() orelse return false;
    var wide: [max + 64]u16 = undefined;
    _ = w.toWide(text, &wide);
    var tw: [64]u16 = undefined;
    _ = w.toWide("Confirm", &tw);
    // MB_YESNO | MB_ICONWARNING, else MB_OK | MB_ICONWARNING:
    const flags: UINT = if (question) 0x4 | 0x30 else 0x30;
    // IDYES:
    return u.MessageBoxW(h, @ptrCast(&wide), @ptrCast(&tw), flags) == 6;
}

// OK: the name typed (a folder: into it; a pattern: as the type;
// a file: the result, checked as the options ask)
fn accept(h: HWND, c: *Choice) bool {
    var pb: [max]u8 = undefined;
    const typed_dir = getText(h, ID_PATH, &pb);
    if (!std.mem.eql(u8, typed_dir, c.getDir()) and isDir(typed_dir)) {
        c.setDir(typed_dir);
        fill(h, c);
        return false;
    }
    var nb: [max]u8 = undefined;
    const name = getText(h, ID_NAME, &nb);
    var jb: [max]u8 = undefined;
    var tb: [max]u8 = undefined;
    if (c.pickFolders()) {
        // empty: the folder shown; a full path as it is:
        const full = name.len >= 2 and name[1] == ':';
        const p = if (name.len == 0) c.getDir() else tidied(&tb, if (full) name else joined(&jb, c.getDir(), name) orelse return false);
        if (!isDir(p)) {
            _ = ask(h, "The folder isn't there.", false);
            return false;
        }
        @memcpy(c.result[0..p.len], p);
        c.result_len = p.len;
        return true;
    }
    if (name.len == 0) return false;
    if (std.mem.indexOfAny(u8, name, "*?") != null) {
        // as the type for now: the list shows those:
        const f = &c.filters[if (c.filter_count < c.filters.len) c.filter_count else c.filters.len - 1];
        f.name_len = @min(name.len, f.name.len);
        @memcpy(f.name[0..f.name_len], name[0..f.name_len]);
        f.spec_len = f.name_len;
        @memcpy(f.spec[0..f.spec_len], name[0..f.spec_len]);
        if (c.filter_count < c.filters.len) c.filter_count += 1;
        c.filter_index = c.filter_count;
        fill(h, c);
        return false;
    }
    var p = tidied(&tb, joined(&jb, c.getDir(), name) orelse return false);
    if (isDir(p)) {
        c.setDir(p);
        setText(h, ID_NAME, "");
        fill(h, c);
        return false;
    }
    // Save: the default extension when the name has none:
    var eb: [max]u8 = undefined;
    if (c.save and c.ext_len > 0 and std.mem.indexOfScalar(u8, baseName(p), '.') == null) {
        p = std.fmt.bufPrint(&eb, "{s}.{s}", .{ p, c.ext[0..c.ext_len] }) catch p;
    }
    const there = exists(p);
    var mb: [max + 64]u8 = undefined;
    if (!c.save and !there and c.options & 0x1000 != 0) { // FOS_FILEMUSTEXIST
        _ = ask(h, std.fmt.bufPrint(&mb, "{s}\nThe file isn't there.", .{p}) catch "The file isn't there.", false);
        return false;
    }
    if (!isDir(parentOf(p))) {
        _ = ask(h, std.fmt.bufPrint(&mb, "{s}\nThe folder isn't there.", .{p}) catch "The folder isn't there.", false);
        return false;
    }
    if (c.save and there and c.options & 0x2 != 0) { // FOS_OVERWRITEPROMPT
        if (!ask(h, std.fmt.bufPrint(&mb, "{s} is there already.\nReplace it?", .{p}) catch "Replace it?", true)) return false;
    }
    @memcpy(c.result[0..p.len], p);
    c.result_len = p.len;
    return true;
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) isize {
    const c = current orelse return 0;
    const u = U() orelse return 0;
    switch (msg) {
        w.WM_INITDIALOG => {
            setText(h, ID_NAME, if (c.pickFolders() and c.name_len == 0) c.getDir() else c.name[0..c.name_len]);
            if (!c.pickFolders()) {
                for (c.filters[0..c.filter_count]) |*f| {
                    var wide: [300]u16 = undefined;
                    var lb: [300]u8 = undefined;
                    const label = if (f.spec_len > 0 and std.mem.indexOf(u8, f.name[0..f.name_len], f.spec[0..f.spec_len]) == null)
                        std.fmt.bufPrint(&lb, "{s} ({s})", .{ f.name[0..f.name_len], f.spec[0..f.spec_len] }) catch f.name[0..f.name_len]
                    else
                        f.name[0..f.name_len];
                    _ = w.toWide(label, &wide);
                    _ = u.SendDlgItemMessageW(h, ID_TYPE, CB_ADDSTRING, 0, @bitCast(@intFromPtr(&wide)));
                }
                if (c.filter_count > 0) _ = u.SendDlgItemMessageW(h, ID_TYPE, CB_SETCURSEL, @min(c.filter_index, c.filter_count) -| 1, 0);
            }
            places.fill(h, ID_PLACES);
            fill(h, c);
            return 1;
        },
        0x0134 => return places.color(h, ID_PLACES, lp), // WM_CTLCOLORLISTBOX
        0x002C => { // WM_MEASUREITEM: the items' rows
            places.measure(h, lp);
            return 1;
        },
        // WM_DRAWITEM:
        0x002B => return @intFromBool(places.drawEntry(ID_LIST, lp, false)),
        w.WM_COMMAND => {
            const id = wp & 0xFFFF;
            const code = wp >> 16;
            // Up, the folder's parent:
            if (id == ID_UP) {
                if (places.parentOf(c.getDir())) |p| {
                    var pb: [max]u8 = undefined;
                    @memcpy(pb[0..p.len], p);
                    c.setDir(pb[0..p.len]);
                    fill(h, c);
                    if (c.pickFolders()) setText(h, ID_NAME, c.getDir());
                }
                return 1;
            }
            // a place chosen, its folder shown:
            if (id == ID_PLACES and code == LBN_SELCHANGE) {
                const i = u.SendDlgItemMessageW(h, ID_PLACES, w.LB_GETCURSEL, 0, 0);
                const p = places.at(i) orelse return 1;
                if (!std.ascii.eqlIgnoreCase(p, c.getDir())) {
                    c.setDir(p);
                    fill(h, c);
                    if (c.pickFolders()) setText(h, ID_NAME, c.getDir());
                }
                return 1;
            }
            if (id == ID_LIST and (code == w.LBN_DBLCLK or code == LBN_SELCHANGE)) {
                const i = u.SendDlgItemMessageW(h, ID_LIST, w.LB_GETCURSEL, 0, 0);
                var lb: [300]u8 = undefined;
                const line = if (i >= 0) lineAt(h, @intCast(i), &lb) orelse return 1 else return 1;
                if (code == w.LBN_DBLCLK) {
                    if (isFolderLine(line) or (line.len == 3 and line[1] == ':')) {
                        enter(h, c, line);
                    } else {
                        setText(h, ID_NAME, line);
                        if (accept(h, c)) _ = u.EndDialog(h, 1);
                    }
                } else if (c.pickFolders()) {
                    // the folder chosen as a full path (".." its parent):
                    var jb: [max]u8 = undefined;
                    const drive = line.len == 3 and line[1] == ':';
                    const p = if (drive) line else if (std.mem.eql(u8, line, "..")) parentOf(c.getDir()) else joined(&jb, c.getDir(), std.mem.trimRight(u8, line, "\\")) orelse return 1;
                    setText(h, ID_NAME, p);
                } else if (!isFolderLine(line) and !(line.len == 3 and line[1] == ':')) {
                    setText(h, ID_NAME, line);
                }
                return 1;
            }
            if (id == ID_TYPE and code == CBN_SELCHANGE) {
                const i = u.SendDlgItemMessageW(h, ID_TYPE, CB_GETCURSEL, 0, 0);
                if (i >= 0) c.filter_index = @intCast(i + 1);
                fill(h, c);
                return 1;
            }
            if (id == IDOK) {
                if (accept(h, c)) _ = u.EndDialog(h, 1);
                return 1;
            }
            if (id == IDCANCEL) {
                _ = u.EndDialog(h, 0);
                return 1;
            }
        },
        else => {},
    }
    return 0;
}

fn show(owner: HWND, c: *Choice) bool {
    const u = U() orelse return false;
    if (current != null) return false;
    if (c.dir_len == 0 or !isDir(c.getDir())) {
        var cb: [max]u8 = undefined;
        c.setDir(zdos.getCwd(&cb));
    }
    var t: Template = .{};
    template(&t, c);
    current = c;
    defer current = null;
    c.result_len = 0;
    return u.DialogBoxIndirectParamW(0, &t.buf, owner, proc, 0) == 1 and c.result_len > 0;
}

// SHELL ITEMS: a path (UTF-8)

const Item = extern struct {
    vtbl: *const ItemVtbl,
    refs: u32,
    len: u16,
    path: [max]u8,

    fn at(self: *const Item) []const u8 {
        return self.path[0..self.len];
    }
};

const ItemVtbl = extern struct {
    QueryInterface: *const fn (*Item, ?*const GUID, ?*P) callconv(cc) HR,
    AddRef: *const fn (*Item) callconv(cc) u32,
    Release: *const fn (*Item) callconv(cc) u32,
    BindToHandler: *const fn (*Item, P, ?*const GUID, ?*const GUID, ?*P) callconv(cc) HR,
    GetParent: *const fn (*Item, ?*?*Item) callconv(cc) HR,
    GetDisplayName: *const fn (*Item, i32, ?*?[*:0]u16) callconv(cc) HR,
    GetAttributes: *const fn (*Item, u32, ?*u32) callconv(cc) HR,
    Compare: *const fn (*Item, ?*Item, u32, ?*i32) callconv(cc) HR,
};

const item_vtbl = ItemVtbl{
    .QueryInterface = itemQuery,
    .AddRef = itemAddRef,
    .Release = itemRelease,
    .BindToHandler = itemBind,
    .GetParent = itemParent,
    .GetDisplayName = itemName,
    .GetAttributes = itemAttributes,
    .Compare = itemCompare,
};

fn newItem(path: []const u8) ?*Item {
    if (path.len > max) return null;
    const it = a.create(Item) catch return null;
    it.* = .{ .vtbl = &item_vtbl, .refs = 1, .len = @intCast(path.len), .path = undefined };
    @memcpy(it.path[0..path.len], path);
    return it;
}

fn itemQuery(self: *Item, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    if (same(id, IID_IUnknown) or same(id, IID_IShellItem)) {
        self.refs += 1;
        o.* = self;
        return S_OK;
    }
    o.* = null;
    return E_NOINTERFACE;
}

fn itemAddRef(self: *Item) callconv(cc) u32 {
    self.refs += 1;
    return self.refs;
}

fn itemRelease(self: *Item) callconv(cc) u32 {
    self.refs -= 1;
    const left = self.refs;
    if (left == 0) a.destroy(self);
    return left;
}

fn itemBind(_: *Item, _: P, _: ?*const GUID, _: ?*const GUID, out: ?*P) callconv(cc) HR {
    if (out) |o| o.* = null;
    return E_NOTIMPL;
}

fn itemParent(self: *Item, out: ?*?*Item) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    const p = parentOf(self.at());
    if (p.len == 0) {
        o.* = null;
        return E_FAIL;
    }
    o.* = newItem(p) orelse return E_OUTOFMEMORY;
    return S_OK;
}

// The whole path for SIGDN_FILESYSPATH, SIGDN_URL and the desktop's
// absolute parsing and editing names, else the name
fn itemName(self: *Item, kind: i32, out: ?*?[*:0]u16) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    const k: u32 = @bitCast(kind);
    const whole = k == 0x80058000 or k == 0x80028000 or k == 0x8004c000 or k == 0x80068000;
    return taskString(if (whole) self.at() else baseName(self.at()), o);
}

fn itemAttributes(self: *Item, mask: u32, out: ?*u32) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    // SFGAO_FILESYSTEM, CANLINK, CANCOPY, CANMOVE:
    var v: u32 = 0x40000000 | 0x00000004 | 0x00000001 | 0x00000002;
    // SFGAO_FOLDER, FILESYSANCESTOR:
    if (isDir(self.at())) v |= 0x20000000 | 0x10000000;
    // SFGAO_STREAM:
    if (exists(self.at()) and !isDir(self.at())) v |= 0x00400000;
    o.* = v & mask;
    return if (o.* == mask) S_OK else S_FALSE;
}

fn itemCompare(self: *Item, other: ?*Item, _: u32, out: ?*i32) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    const x = other orelse return E_INVALIDARG;
    var b: [max]u8 = undefined;
    const p = pathOf(@ptrCast(x), &b) orelse return E_FAIL;
    o.* = if (std.ascii.eqlIgnoreCase(self.at(), p)) 0 else 1;
    return if (o.* == 0) S_OK else S_FALSE;
}

// Any IShellItem's path: its SIGDN_FILESYSPATH
const AnyItem = extern struct { vtbl: *const ItemVtbl };

fn pathOf(item: ?*AnyItem, buf: []u8) ?[]const u8 {
    const x = item orelse return null;
    var name: ?[*:0]u16 = null;
    if (x.vtbl.GetDisplayName(@ptrCast(x), @bitCast(@as(u32, 0x80058000)), &name) != S_OK) return null;
    const n = name orelse return null;
    defer if (core.O()) |ole| ole.CoTaskMemFree(n);
    return w.fromWide(n, -1, buf);
}

// IShellItemArray: one item

const Items = extern struct {
    vtbl: *const ItemsVtbl,
    refs: u32,
    item: *Item,
};

const ItemsVtbl = extern struct {
    QueryInterface: *const fn (*Items, ?*const GUID, ?*P) callconv(cc) HR,
    AddRef: *const fn (*Items) callconv(cc) u32,
    Release: *const fn (*Items) callconv(cc) u32,
    BindToHandler: *const fn (*Items, P, ?*const GUID, ?*const GUID, ?*P) callconv(cc) HR,
    GetPropertyStore: *const fn (*Items, u32, ?*const GUID, ?*P) callconv(cc) HR,
    GetPropertyDescriptionList: *const fn (*Items, P, ?*const GUID, ?*P) callconv(cc) HR,
    GetAttributes: *const fn (*Items, u32, u32, ?*u32) callconv(cc) HR,
    GetCount: *const fn (*Items, ?*u32) callconv(cc) HR,
    GetItemAt: *const fn (*Items, u32, ?*?*Item) callconv(cc) HR,
    EnumItems: *const fn (*Items, ?*P) callconv(cc) HR,
};

const items_vtbl = ItemsVtbl{
    .QueryInterface = itemsQuery,
    .AddRef = itemsAddRef,
    .Release = itemsRelease,
    .BindToHandler = itemsBind,
    .GetPropertyStore = itemsStore,
    .GetPropertyDescriptionList = itemsDescriptions,
    .GetAttributes = itemsAttributes,
    .GetCount = itemsCount,
    .GetItemAt = itemsAt,
    .EnumItems = itemsEnum,
};

fn itemsQuery(self: *Items, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    if (same(id, IID_IUnknown) or same(id, IID_IShellItemArray)) {
        self.refs += 1;
        o.* = self;
        return S_OK;
    }
    o.* = null;
    return E_NOINTERFACE;
}

fn itemsAddRef(self: *Items) callconv(cc) u32 {
    self.refs += 1;
    return self.refs;
}

fn itemsRelease(self: *Items) callconv(cc) u32 {
    self.refs -= 1;
    const left = self.refs;
    if (left == 0) {
        _ = itemRelease(self.item);
        a.destroy(self);
    }
    return left;
}

fn itemsBind(_: *Items, _: P, _: ?*const GUID, _: ?*const GUID, out: ?*P) callconv(cc) HR {
    if (out) |o| o.* = null;
    return E_NOTIMPL;
}

fn itemsStore(_: *Items, _: u32, _: ?*const GUID, out: ?*P) callconv(cc) HR {
    if (out) |o| o.* = null;
    return E_NOTIMPL;
}

fn itemsDescriptions(_: *Items, _: P, _: ?*const GUID, out: ?*P) callconv(cc) HR {
    if (out) |o| o.* = null;
    return E_NOTIMPL;
}

fn itemsAttributes(self: *Items, _: u32, mask: u32, out: ?*u32) callconv(cc) HR {
    return itemAttributes(self.item, mask, out);
}

fn itemsCount(_: *Items, out: ?*u32) callconv(cc) HR {
    (out orelse return E_INVALIDARG).* = 1;
    return S_OK;
}

fn itemsAt(self: *Items, i: u32, out: ?*?*Item) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    if (i != 0) {
        o.* = null;
        return E_INVALIDARG;
    }
    self.item.refs += 1;
    o.* = self.item;
    return S_OK;
}

fn itemsEnum(_: *Items, out: ?*P) callconv(cc) HR {
    if (out) |o| o.* = null;
    return E_NOTIMPL;
}

// IFILEDIALOGCUSTOMIZE: the dialog's second face; check buttons
// remember their state, the rest is taken and ignored

const Custom = *const *const CustomVtbl;
const DW = u32;

const CustomVtbl = extern struct {
    QueryInterface: *const fn (Custom, ?*const GUID, ?*P) callconv(cc) HR,
    AddRef: *const fn (Custom) callconv(cc) u32,
    Release: *const fn (Custom) callconv(cc) u32,
    EnableOpenDropDown: *const fn (Custom, DW) callconv(cc) HR,
    AddMenu: *const fn (Custom, DW, CW) callconv(cc) HR,
    AddPushButton: *const fn (Custom, DW, CW) callconv(cc) HR,
    AddComboBox: *const fn (Custom, DW) callconv(cc) HR,
    AddRadioButtonList: *const fn (Custom, DW) callconv(cc) HR,
    AddCheckButton: *const fn (Custom, DW, CW, w.BOOL) callconv(cc) HR,
    AddEditBox: *const fn (Custom, DW, CW) callconv(cc) HR,
    AddSeparator: *const fn (Custom, DW) callconv(cc) HR,
    AddText: *const fn (Custom, DW, CW) callconv(cc) HR,
    SetControlLabel: *const fn (Custom, DW, CW) callconv(cc) HR,
    GetControlState: *const fn (Custom, DW, ?*DW) callconv(cc) HR,
    SetControlState: *const fn (Custom, DW, DW) callconv(cc) HR,
    GetEditBoxText: *const fn (Custom, DW, ?*?[*:0]u16) callconv(cc) HR,
    SetEditBoxText: *const fn (Custom, DW, CW) callconv(cc) HR,
    GetCheckButtonState: *const fn (Custom, DW, ?*w.BOOL) callconv(cc) HR,
    SetCheckButtonState: *const fn (Custom, DW, w.BOOL) callconv(cc) HR,
    AddControlItem: *const fn (Custom, DW, DW, CW) callconv(cc) HR,
    RemoveControlItem: *const fn (Custom, DW, DW) callconv(cc) HR,
    RemoveAllControlItems: *const fn (Custom, DW) callconv(cc) HR,
    GetControlItemState: *const fn (Custom, DW, DW, ?*DW) callconv(cc) HR,
    SetControlItemState: *const fn (Custom, DW, DW, DW) callconv(cc) HR,
    GetSelectedControlItem: *const fn (Custom, DW, ?*DW) callconv(cc) HR,
    SetSelectedControlItem: *const fn (Custom, DW, DW) callconv(cc) HR,
    StartVisualGroup: *const fn (Custom, DW, CW) callconv(cc) HR,
    EndVisualGroup: *const fn (Custom) callconv(cc) HR,
    MakeProminent: *const fn (Custom, DW) callconv(cc) HR,
    SetControlItemText: *const fn (Custom, DW, DW, CW) callconv(cc) HR,
};

fn dialogOf(c: Custom) *Dialog {
    return @alignCast(@fieldParentPtr("custom", @constCast(c)));
}

fn cQuery(c: Custom, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    return dQuery(dialogOf(c), id, out);
}
fn cAddRef(c: Custom) callconv(cc) u32 {
    return dAddRef(dialogOf(c));
}
fn cRelease(c: Custom) callconv(cc) u32 {
    return dRelease(dialogOf(c));
}
fn cId(_: Custom, _: DW) callconv(cc) HR {
    return S_OK;
}
fn cIdText(_: Custom, _: DW, _: CW) callconv(cc) HR {
    return S_OK;
}
fn cIdId(_: Custom, _: DW, _: DW) callconv(cc) HR {
    return S_OK;
}
fn cIdIdText(_: Custom, _: DW, _: DW, _: CW) callconv(cc) HR {
    return S_OK;
}
fn cIdIdId(_: Custom, _: DW, _: DW, _: DW) callconv(cc) HR {
    return S_OK;
}
fn cNone(_: Custom) callconv(cc) HR {
    return S_OK;
}
fn cGetState(_: Custom, _: DW, out: ?*DW) callconv(cc) HR {
    (out orelse return E_INVALIDARG).* = 3; // CDCS_ENABLED | CDCS_VISIBLE
    return S_OK;
}
fn cGetItemState(_: Custom, _: DW, _: DW, out: ?*DW) callconv(cc) HR {
    (out orelse return E_INVALIDARG).* = 3;
    return S_OK;
}
fn cGetText(_: Custom, _: DW, out: ?*?[*:0]u16) callconv(cc) HR {
    if (out) |o| o.* = null;
    return E_NOTIMPL;
}
fn cGetSelected(_: Custom, _: DW, out: ?*DW) callconv(cc) HR {
    if (out) |o| o.* = 0;
    return E_FAIL;
}
fn cAddCheck(c: Custom, id: DW, _: CW, on: w.BOOL) callconv(cc) HR {
    const ch = dialogOf(c).choice;
    if (ch.check(id) == null) {
        if (ch.check_count == ch.checks.len) return E_OUTOFMEMORY;
        ch.checks[ch.check_count] = .{ .id = id, .on = false };
        ch.check_count += 1;
    }
    ch.check(id).?.on = on != 0;
    return S_OK;
}
fn cGetCheck(c: Custom, id: DW, out: ?*w.BOOL) callconv(cc) HR {
    const k = dialogOf(c).choice.check(id) orelse return E_INVALIDARG;
    (out orelse return E_INVALIDARG).* = @intFromBool(k.on);
    return S_OK;
}
fn cSetCheck(c: Custom, id: DW, on: w.BOOL) callconv(cc) HR {
    const k = dialogOf(c).choice.check(id) orelse return E_INVALIDARG;
    k.on = on != 0;
    return S_OK;
}

const custom_vtbl = CustomVtbl{
    .QueryInterface = cQuery,
    .AddRef = cAddRef,
    .Release = cRelease,
    .EnableOpenDropDown = cId,
    .AddMenu = cIdText,
    .AddPushButton = cIdText,
    .AddComboBox = cId,
    .AddRadioButtonList = cId,
    .AddCheckButton = cAddCheck,
    .AddEditBox = cIdText,
    .AddSeparator = cId,
    .AddText = cIdText,
    .SetControlLabel = cIdText,
    .GetControlState = cGetState,
    .SetControlState = cIdId,
    .GetEditBoxText = cGetText,
    .SetEditBoxText = cIdText,
    .GetCheckButtonState = cGetCheck,
    .SetCheckButtonState = cSetCheck,
    .AddControlItem = cIdIdText,
    .RemoveControlItem = cIdId,
    .RemoveAllControlItems = cId,
    .GetControlItemState = cGetItemState,
    .SetControlItemState = cIdIdId,
    .GetSelectedControlItem = cGetSelected,
    .SetSelectedControlItem = cIdId,
    .StartVisualGroup = cIdText,
    .EndVisualGroup = cNone,
    .MakeProminent = cId,
    .SetControlItemText = cIdIdText,
};

// THE DIALOG OBJECT: IFileOpenDialog or IFileSaveDialog, with
// IFileDialog and IModalWindow

const Dialog = extern struct {
    vtbl: *const anyopaque,
    refs: u32,
    choice: *Choice,
    custom: *const CustomVtbl = &custom_vtbl, // IFileDialogCustomize
};

const COMDLG_FILTERSPEC = extern struct { name: CW, spec: CW };

const FileDialogVtbl = extern struct {
    QueryInterface: *const fn (*Dialog, ?*const GUID, ?*P) callconv(cc) HR,
    AddRef: *const fn (*Dialog) callconv(cc) u32,
    Release: *const fn (*Dialog) callconv(cc) u32,
    Show: *const fn (*Dialog, HWND) callconv(cc) HR,
    SetFileTypes: *const fn (*Dialog, UINT, ?[*]const COMDLG_FILTERSPEC) callconv(cc) HR,
    SetFileTypeIndex: *const fn (*Dialog, UINT) callconv(cc) HR,
    GetFileTypeIndex: *const fn (*Dialog, ?*UINT) callconv(cc) HR,
    Advise: *const fn (*Dialog, P, ?*u32) callconv(cc) HR,
    Unadvise: *const fn (*Dialog, u32) callconv(cc) HR,
    SetOptions: *const fn (*Dialog, u32) callconv(cc) HR,
    GetOptions: *const fn (*Dialog, ?*u32) callconv(cc) HR,
    SetDefaultFolder: *const fn (*Dialog, ?*AnyItem) callconv(cc) HR,
    SetFolder: *const fn (*Dialog, ?*AnyItem) callconv(cc) HR,
    GetFolder: *const fn (*Dialog, ?*?*Item) callconv(cc) HR,
    GetCurrentSelection: *const fn (*Dialog, ?*?*Item) callconv(cc) HR,
    SetFileName: *const fn (*Dialog, CW) callconv(cc) HR,
    GetFileName: *const fn (*Dialog, ?*?[*:0]u16) callconv(cc) HR,
    SetTitle: *const fn (*Dialog, CW) callconv(cc) HR,
    SetOkButtonLabel: *const fn (*Dialog, CW) callconv(cc) HR,
    SetFileNameLabel: *const fn (*Dialog, CW) callconv(cc) HR,
    GetResult: *const fn (*Dialog, ?*?*Item) callconv(cc) HR,
    AddPlace: *const fn (*Dialog, ?*AnyItem, i32) callconv(cc) HR,
    SetDefaultExtension: *const fn (*Dialog, CW) callconv(cc) HR,
    Close: *const fn (*Dialog, HR) callconv(cc) HR,
    SetClientGuid: *const fn (*Dialog, ?*const GUID) callconv(cc) HR,
    ClearClientData: *const fn (*Dialog) callconv(cc) HR,
    SetFilter: *const fn (*Dialog, P) callconv(cc) HR,
};

const OpenVtbl = extern struct {
    base: FileDialogVtbl,
    GetResults: *const fn (*Dialog, ?*?*Items) callconv(cc) HR,
    GetSelectedItems: *const fn (*Dialog, ?*?*Items) callconv(cc) HR,
};

const SaveVtbl = extern struct {
    base: FileDialogVtbl,
    SetSaveAsItem: *const fn (*Dialog, ?*AnyItem) callconv(cc) HR,
    SetProperties: *const fn (*Dialog, P) callconv(cc) HR,
    SetCollectedProperties: *const fn (*Dialog, P, w.BOOL) callconv(cc) HR,
    GetProperties: *const fn (*Dialog, ?*P) callconv(cc) HR,
    ApplyProperties: *const fn (*Dialog, P, P, HWND, P) callconv(cc) HR,
};

const base_vtbl = FileDialogVtbl{
    .QueryInterface = dQuery,
    .AddRef = dAddRef,
    .Release = dRelease,
    .Show = dShow,
    .SetFileTypes = dSetFileTypes,
    .SetFileTypeIndex = dSetFileTypeIndex,
    .GetFileTypeIndex = dGetFileTypeIndex,
    .Advise = dAdvise,
    .Unadvise = dUnadvise,
    .SetOptions = dSetOptions,
    .GetOptions = dGetOptions,
    .SetDefaultFolder = dSetDefaultFolder,
    .SetFolder = dSetFolder,
    .GetFolder = dGetFolder,
    .GetCurrentSelection = dGetCurrentSelection,
    .SetFileName = dSetFileName,
    .GetFileName = dGetFileName,
    .SetTitle = dSetTitle,
    .SetOkButtonLabel = dSetOkButtonLabel,
    .SetFileNameLabel = dSetFileNameLabel,
    .GetResult = dGetResult,
    .AddPlace = dAddPlace,
    .SetDefaultExtension = dSetDefaultExtension,
    .Close = dClose,
    .SetClientGuid = dSetClientGuid,
    .ClearClientData = dClearClientData,
    .SetFilter = dSetFilter,
};

const open_vtbl = OpenVtbl{ .base = base_vtbl, .GetResults = dGetResults, .GetSelectedItems = dGetSelectedItems };
const save_vtbl = SaveVtbl{
    .base = base_vtbl,
    .SetSaveAsItem = dSetSaveAsItem,
    .SetProperties = dSetProperties,
    .SetCollectedProperties = dSetCollectedProperties,
    .GetProperties = dGetProperties,
    .ApplyProperties = dApplyProperties,
};

fn newDialog(save: bool) ?*Dialog {
    const c = a.create(Choice) catch return null;
    // Windows' defaults: open: the path and the file there; save: the
    // path there, asked before replacing:
    c.* = .{ .save = save, .options = if (save) 0x800 | 0x2 | 0x4 else 0x800 | 0x1000 };
    const d = a.create(Dialog) catch {
        a.destroy(c);
        return null;
    };
    d.* = .{ .vtbl = if (save) @ptrCast(&save_vtbl) else @ptrCast(&open_vtbl), .refs = 1, .choice = c };
    return d;
}

fn dQuery(self: *Dialog, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    const save = self.choice.save;
    if (same(id, IID_IUnknown) or same(id, IID_IModalWindow) or same(id, IID_IFileDialog) or
        (!save and same(id, IID_IFileOpenDialog)) or (save and same(id, IID_IFileSaveDialog)))
    {
        self.refs += 1;
        o.* = self;
        return S_OK;
    }
    if (same(id, IID_IFileDialogCustomize)) {
        self.refs += 1;
        o.* = @ptrCast(&self.custom);
        return S_OK;
    }
    o.* = null;
    return E_NOINTERFACE;
}

fn dAddRef(self: *Dialog) callconv(cc) u32 {
    self.refs += 1;
    return self.refs;
}

fn dRelease(self: *Dialog) callconv(cc) u32 {
    self.refs -= 1;
    const left = self.refs;
    if (left == 0) {
        a.destroy(self.choice);
        a.destroy(self);
    }
    return left;
}

fn dShow(self: *Dialog, owner: HWND) callconv(cc) HR {
    return if (show(owner, self.choice)) S_OK else CANCELLED;
}

fn dSetFileTypes(self: *Dialog, n: UINT, specs: ?[*]const COMDLG_FILTERSPEC) callconv(cc) HR {
    const c = self.choice;
    const list = specs orelse return E_INVALIDARG;
    c.filter_count = @min(n, c.filters.len);
    for (list[0..c.filter_count], c.filters[0..c.filter_count]) |sp, *f| {
        f.* = .{};
        f.name_len = wideCopy(&f.name, sp.name).len;
        f.spec_len = wideCopy(&f.spec, sp.spec).len;
    }
    return S_OK;
}

fn dSetFileTypeIndex(self: *Dialog, i: UINT) callconv(cc) HR {
    self.choice.filter_index = @max(i, 1);
    return S_OK;
}

fn dGetFileTypeIndex(self: *Dialog, out: ?*UINT) callconv(cc) HR {
    (out orelse return E_INVALIDARG).* = @intCast(self.choice.filter_index);
    return S_OK;
}

fn dAdvise(_: *Dialog, _: P, cookie: ?*u32) callconv(cc) HR {
    if (cookie) |k| k.* = 1;
    return S_OK;
}

fn dUnadvise(_: *Dialog, _: u32) callconv(cc) HR {
    return S_OK;
}

fn dSetOptions(self: *Dialog, o: u32) callconv(cc) HR {
    self.choice.options = o;
    return S_OK;
}

fn dGetOptions(self: *Dialog, out: ?*u32) callconv(cc) HR {
    (out orelse return E_INVALIDARG).* = self.choice.options;
    return S_OK;
}

fn dSetDefaultFolder(self: *Dialog, item: ?*AnyItem) callconv(cc) HR {
    if (self.choice.dir_len > 0) return S_OK; // SetFolder's comes first
    return dSetFolder(self, item);
}

fn dSetFolder(self: *Dialog, item: ?*AnyItem) callconv(cc) HR {
    var b: [max]u8 = undefined;
    const p = pathOf(item, &b) orelse return E_INVALIDARG;
    self.choice.setDir(p);
    return S_OK;
}

fn dGetFolder(self: *Dialog, out: ?*?*Item) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    var cb: [max]u8 = undefined;
    const d = if (self.choice.dir_len > 0) self.choice.getDir() else zdos.getCwd(&cb);
    o.* = newItem(d) orelse return E_OUTOFMEMORY;
    return S_OK;
}

fn dGetCurrentSelection(_: *Dialog, out: ?*?*Item) callconv(cc) HR {
    if (out) |o| o.* = null;
    return E_FAIL;
}

fn dSetFileName(self: *Dialog, name: CW) callconv(cc) HR {
    var b: [max]u8 = undefined;
    self.choice.setName(wideCopy(&b, name));
    return S_OK;
}

fn dGetFileName(self: *Dialog, out: ?*?[*:0]u16) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    const c = self.choice;
    return taskString(if (c.result_len > 0) baseName(c.result[0..c.result_len]) else c.name[0..c.name_len], o);
}

fn dSetTitle(self: *Dialog, t: CW) callconv(cc) HR {
    self.choice.title_len = wideCopy(&self.choice.title, t).len;
    return S_OK;
}

fn dSetOkButtonLabel(self: *Dialog, t: CW) callconv(cc) HR {
    self.choice.ok_len = wideCopy(&self.choice.ok, t).len;
    return S_OK;
}

fn dSetFileNameLabel(_: *Dialog, _: CW) callconv(cc) HR {
    return S_OK;
}

fn dGetResult(self: *Dialog, out: ?*?*Item) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    const c = self.choice;
    if (c.result_len == 0) {
        o.* = null;
        return E_FAIL;
    }
    o.* = newItem(c.result[0..c.result_len]) orelse return E_OUTOFMEMORY;
    return S_OK;
}

fn dAddPlace(_: *Dialog, _: ?*AnyItem, _: i32) callconv(cc) HR {
    return S_OK;
}

fn dSetDefaultExtension(self: *Dialog, ext: CW) callconv(cc) HR {
    var b: [64]u8 = undefined;
    const e = std.mem.trimLeft(u8, wideCopy(&b, ext), ".");
    self.choice.ext_len = @min(e.len, self.choice.ext.len);
    @memcpy(self.choice.ext[0..self.choice.ext_len], e[0..self.choice.ext_len]);
    return S_OK;
}

fn dClose(_: *Dialog, _: HR) callconv(cc) HR {
    return S_OK;
}

fn dSetClientGuid(_: *Dialog, _: ?*const GUID) callconv(cc) HR {
    return S_OK;
}

fn dClearClientData(_: *Dialog) callconv(cc) HR {
    return S_OK;
}

fn dSetFilter(_: *Dialog, _: P) callconv(cc) HR {
    return S_OK;
}

fn dGetResults(self: *Dialog, out: ?*?*Items) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    var item: ?*Item = null;
    const r = dGetResult(self, &item);
    if (r != S_OK) return r;
    const list = a.create(Items) catch {
        _ = itemRelease(item.?);
        return E_OUTOFMEMORY;
    };
    list.* = .{ .vtbl = &items_vtbl, .refs = 1, .item = item.? };
    o.* = list;
    return S_OK;
}

fn dGetSelectedItems(self: *Dialog, out: ?*?*Items) callconv(cc) HR {
    return dGetResults(self, out);
}

// Saving as an item: its folder and name
fn dSetSaveAsItem(self: *Dialog, item: ?*AnyItem) callconv(cc) HR {
    var b: [max]u8 = undefined;
    const p = pathOf(item, &b) orelse return E_INVALIDARG;
    self.choice.setDir(parentOf(p));
    self.choice.setName(baseName(p));
    return S_OK;
}

fn dSetProperties(_: *Dialog, _: P) callconv(cc) HR {
    return S_OK;
}

fn dSetCollectedProperties(_: *Dialog, _: P, _: w.BOOL) callconv(cc) HR {
    return S_OK;
}

fn dGetProperties(_: *Dialog, out: ?*P) callconv(cc) HR {
    if (out) |o| o.* = null;
    return E_NOTIMPL;
}

fn dApplyProperties(_: *Dialog, _: P, _: P, _: HWND, _: P) callconv(cc) HR {
    return S_OK;
}

// THE CLASS FACTORY (DllGetClassObject: OLE.ZDL's CoCreateInstance)

const Factory = extern struct { vtbl: *const FactoryVtbl, kind: enum(u8) { open, save, taskbar } };

const FactoryVtbl = extern struct {
    QueryInterface: *const fn (*Factory, ?*const GUID, ?*P) callconv(cc) HR,
    AddRef: *const fn (*Factory) callconv(cc) u32,
    Release: *const fn (*Factory) callconv(cc) u32,
    CreateInstance: *const fn (*Factory, P, ?*const GUID, ?*P) callconv(cc) HR,
    LockServer: *const fn (*Factory, w.BOOL) callconv(cc) HR,
};

const factory_vtbl = FactoryVtbl{ .QueryInterface = fQuery, .AddRef = fAddRef, .Release = fRelease, .CreateInstance = fCreate, .LockServer = fLock };
var open_factory = Factory{ .vtbl = &factory_vtbl, .kind = .open };
var save_factory = Factory{ .vtbl = &factory_vtbl, .kind = .save };
var taskbar_factory = Factory{ .vtbl = &factory_vtbl, .kind = .taskbar };

fn fQuery(self: *Factory, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    if (same(id, IID_IUnknown) or same(id, IID_IClassFactory)) {
        o.* = self;
        return S_OK;
    }
    o.* = null;
    return E_NOINTERFACE;
}

// static: always there
fn fAddRef(_: *Factory) callconv(cc) u32 {
    return 2;
}

fn fRelease(_: *Factory) callconv(cc) u32 {
    return 1;
}

fn fCreate(self: *Factory, outer: P, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    if (outer != null) return CLASS_E_NOAGGREGATION;
    if (self.kind == .taskbar) return taskbar.create(id, o);
    const d = newDialog(self.kind == .save) orelse return E_OUTOFMEMORY;
    const r = dQuery(d, id, o);
    _ = dRelease(d);
    return r;
}

fn fLock(_: *Factory, _: w.BOOL) callconv(cc) HR {
    return S_OK;
}

pub fn DllGetClassObject(clsid: ?*const GUID, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    const f = if (same(clsid, CLSID_FileOpenDialog)) &open_factory else if (same(clsid, CLSID_FileSaveDialog)) &save_factory else if (same(clsid, taskbar.CLSID_TaskbarList)) &taskbar_factory else return CLASS_E_CLASSNOTAVAILABLE;
    return fQuery(f, id, o);
}

// ITEMS BY NAME AND THE SHELL'S OTHER CALLS

pub fn SHCreateItemFromParsingName(name: CW, _: P, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    var b: [max]u8 = undefined;
    var tb: [max]u8 = undefined;
    const raw = wideCopy(&b, name);
    if (raw.len == 0) return E_INVALIDARG;
    const p = tidied(&tb, raw);
    if (!exists(p) and !(p.len == 3 and p[1] == ':')) return NOT_FOUND;
    const it = newItem(p) orelse return E_OUTOFMEMORY;
    const r = itemQuery(it, id, o);
    _ = itemRelease(it);
    return r;
}

pub fn SHParseDisplayName(name: CW, _: P, out: ?*P, want: u32, got: ?*u32) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    var b: [max]u8 = undefined;
    const p = wideCopy(&b, name);
    if (!exists(p) and folders.virtualName(p) == null) return NOT_FOUND;
    o.* = folders.pidlOf(p) orelse return E_OUTOFMEMORY;
    if (got) |g| g.* = want & (if (isDir(p)) @as(u32, 0x60000000) else 0x40000000);
    return S_OK;
}

// SHGDFIL_FINDDATA: the item's WIN32_FIND_DATAW (KERNEL's FindFirstFile)
pub fn SHGetDataFromIDListW(_: P, pidl: P, kind: i32, out: ?*anyopaque, size: i32) callconv(cc) HR {
    if (kind != 1 or size < @sizeOf(zdos.kernel_api.WIN32_FIND_DATAW)) return E_INVALIDARG;
    var b: [max]u8 = undefined;
    const p = folders.pathOfPidl(pidl, &b) orelse return E_INVALIDARG;
    const k = core.K() orelse return E_FAIL;
    var wide: [max + 1]u16 = undefined;
    _ = w.toWide(p, &wide);
    const fd: *zdos.kernel_api.WIN32_FIND_DATAW = @ptrCast(@alignCast(out orelse return E_INVALIDARG));
    const h = k.FindFirstFileW(@ptrCast(&wide), fd);
    if (h == std.math.maxInt(usize)) return NOT_FOUND;
    _ = k.FindClose(h);
    return S_OK;
}

// The folder opened in Files; for an item (a whole path, no
// children named) its folder, the item picked out
pub fn SHOpenFolderAndSelectItems(pidl: P, n: UINT, _: ?[*]const P, _: u32) callconv(cc) HR {
    var b: [max]u8 = undefined;
    const p = folders.pathOfPidl(pidl, &b) orelse return E_INVALIDARG;
    const ok = if (isDir(p) and n > 0) core.openFolder(p, false) else core.openFolder(p, !isDir(p));
    return if (ok) S_OK else E_FAIL;
}

// Folders down to the last, made where missing: ERROR_SUCCESS, else
// ERROR_ALREADY_EXISTS (183), ERROR_PATH_NOT_FOUND (3), ERROR_BAD_PATHNAME
pub fn SHCreateDirectoryExW(_: HWND, path: CW, _: P) callconv(cc) i32 {
    var b: [max]u8 = undefined;
    var tb: [max]u8 = undefined;
    const raw = wideCopy(&b, path);
    if (raw.len < 3 or raw[1] != ':') return 161; // ERROR_BAD_PATHNAME
    const p = tidied(&tb, raw);
    if (isDir(p)) return 183;
    var i: usize = 3;
    while (i <= p.len) : (i += 1) {
        if (i < p.len and p[i] != '\\') continue;
        const part = p[0..i];
        if (!isDir(part)) zdos.makeDir(part) catch return 3;
    }
    return 0;
}

pub fn SHCreateDirectory(h: HWND, path: CW) callconv(cc) i32 {
    return SHCreateDirectoryExW(h, path, null);
}

// Shortcuts' names ("Shortcut to x"): no shortcuts made here
pub fn SHGetNewLinkInfoW(_: CW, _: CW, _: ?[*]u16, _: ?*w.BOOL, _: UINT) callconv(cc) w.BOOL {
    return 0;
}

// No list of recent documents kept
pub fn SHAddToRecentDocs(_: UINT, _: ?*const anyopaque) callconv(cc) void {
    return;
}

// Windows' taskbar grouping and its per-window properties: not here
pub fn SHGetPropertyStoreForWindow(_: HWND, _: ?*const GUID, out: ?*P) callconv(cc) HR {
    if (out) |o| o.* = null;
    return E_NOTIMPL;
}

// The program's application ID (kept for it, no taskbar groups)
var app_id: [130]u16 = undefined;
var app_id_len: ?usize = null;

pub fn SetCurrentProcessExplicitAppUserModelID(id: CW) callconv(cc) HR {
    const p = id orelse return E_INVALIDARG;
    const n = std.mem.len(p);
    if (n >= app_id.len) return E_INVALIDARG;
    @memcpy(app_id[0..n], p[0..n]);
    app_id_len = n;
    return S_OK;
}

pub fn GetCurrentProcessExplicitAppUserModelID(out: ?*?[*:0]u16) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    const n = app_id_len orelse return E_FAIL;
    const ole = core.O() orelse return E_FAIL;
    const m: [*]u16 = @ptrCast(@alignCast(ole.CoTaskMemAlloc((n + 1) * 2) orelse return E_OUTOFMEMORY));
    @memcpy(m[0..n], app_id[0..n]);
    m[n] = 0;
    o.* = @ptrCast(m);
    return S_OK;
}

// ABOUT BOXES: "Title#First line" (no '#': both the name), the
// program's other text below ZDOS's line; its icon isn't shown
fn about(h: HWND, app: []const u8, other: []const u8) i32 {
    const u = U() orelse return 0;
    const cut = std.mem.indexOfScalar(u8, app, '#');
    const title = if (cut) |i| app[0..i] else app;
    const first = if (cut) |i| app[i + 1 ..] else app;
    var tb: [max + 64]u8 = undefined;
    const text = std.fmt.bufPrint(&tb, "{s}\nZDOS\n\n{s}", .{ first, other }) catch return 0;
    var cb: [max]u8 = undefined;
    const caption = std.fmt.bufPrint(&cb, "About {s}", .{title}) catch return 0;
    var wt: [max + 65]u16 = undefined;
    wt[w.toWide(text, wt[0 .. wt.len - 1])] = 0;
    var wc: [max + 1]u16 = undefined;
    wc[w.toWide(caption, wc[0 .. wc.len - 1])] = 0;
    // MB_OK | MB_ICONINFORMATION:
    _ = u.MessageBoxW(h, @ptrCast(&wt), @ptrCast(&wc), 0x40);
    return 1;
}

pub fn ShellAboutW(h: HWND, app: ?[*:0]const u16, other: ?[*:0]const u16, _: usize) callconv(cc) i32 {
    var ab: [max]u8 = undefined;
    var ob: [max]u8 = undefined;
    const x = if (app) |p| w.fromWide(p, -1, &ab) else "";
    const y = if (other) |p| w.fromWide(p, -1, &ob) else "";
    return about(h, x, y);
}

pub fn ShellAboutA(h: HWND, app: ?[*:0]const u8, other: ?[*:0]const u8, _: usize) callconv(cc) i32 {
    return about(h, if (app) |p| std.mem.span(p) else "", if (other) |p| std.mem.span(p) else "");
}
