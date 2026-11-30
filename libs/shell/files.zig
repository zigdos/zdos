// FILES: SHFileOperation (copy, move, delete and rename; folders
// with what's in them; wildcards in the last part of a name;
// no recycle bin: deleted is gone; asks before deleting and before
// replacing a file, unless FOF_NOCONFIRMATION) and SHGetFileInfo
// (a name's type, attributes, the system image list's index:
// a file's or a folder's picture). No icons from files yet.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../shell.zig");
const folders = @import("folders.zig");
const s = zdos.shell_api;
const w = zdos.win32;
const cc = core.cc;
const BOOL = w.BOOL;
const UINT = w.UINT;
const HANDLE = w.HANDLE;

const FO_MOVE = 1;
const FO_COPY = 2;
const FO_DELETE = 3;
const FO_RENAME = 4;
const FOF_MULTIDESTFILES = 0x0001;
const FOF_RENAMEONCOLLISION = 0x0008;
const FOF_NOCONFIRMATION = 0x0010;
const FOF_FILESONLY = 0x0080;
const FOF_NORECURSION = 0x1000;
const DE_INVALIDFILES = 0x7C;
const DE_ACCESSDENIED = 0x78;
const ERROR_CANCELLED = 1223;

// A pattern's * and ? against a name, case ignored
fn matches(pat: []const u8, name: []const u8) bool {
    if (pat.len == 0) return name.len == 0;
    if (pat[0] == '*') {
        var i: usize = 0;
        while (i <= name.len) : (i += 1) if (matches(pat[1..], name[i..])) return true;
        return false;
    }
    if (name.len == 0) return false;
    if (pat[0] != '?' and std.ascii.toUpper(pat[0]) != std.ascii.toUpper(name[0])) return false;
    return matches(pat[1..], name[1..]);
}

fn join(buf: []u8, dir: []const u8, name: []const u8) ?[]const u8 {
    const sep = if (dir.len > 0 and dir[dir.len - 1] == '\\') "" else "\\";
    return std.fmt.bufPrint(buf, "{s}{s}{s}", .{ dir, sep, name }) catch null;
}

fn isDir(path: []const u8) bool {
    const st = zdos.stat(path) catch return false;
    return st.is_dir;
}

fn exists(path: []const u8) bool {
    _ = zdos.stat(path) catch return false;
    return true;
}

// A folder and what's in it, copied
fn copyTree(from: []const u8, to: []const u8) bool {
    if (!isDir(from)) return if (zdos.copy(from, to)) true else |_| false;
    zdos.makeDir(to) catch if (!isDir(to)) return false;
    const d = zdos.openDir(from) catch return false;
    defer d.close();
    var e: zdos.DirEntry = undefined;
    var ok = true;
    while (d.next(&e) catch false) {
        const n = e.name();
        if (std.mem.eql(u8, n, ".") or std.mem.eql(u8, n, "..")) continue;
        var fb: [600]u8 = undefined;
        var tb: [600]u8 = undefined;
        const f = join(&fb, from, n) orelse return false;
        const t = join(&tb, to, n) orelse return false;
        if (!copyTree(f, t)) ok = false;
    }
    return ok;
}

fn remove(path: []const u8) bool {
    if (isDir(path)) return if (zdos.deleteTree(path)) true else |_| false;
    return if (zdos.delete(path)) true else |_| false;
}

// "name (2).ext" ... for FOF_RENAMEONCOLLISION
fn freeName(buf: []u8, path: []const u8) []const u8 {
    if (!exists(path)) return path;
    const ext = std.fs.path.extension(path);
    const stem = path[0 .. path.len - ext.len];
    var n: u32 = 2;
    while (n < 1000) : (n += 1) {
        const p = std.fmt.bufPrint(buf, "{s} ({d}){s}", .{ stem, n, ext }) catch return path;
        if (!exists(p)) return p;
    }
    return path;
}

// ASKING: the program's window over USER.ZDL's message box

var user: ?*const zdos.user_api.Api = null;

const Answer = enum { yes, no, cancel };

fn ask(hwnd: w.HWND, text: []const u8, title: []const u8, cancel: bool) Answer {
    if (user == null) user = zdos.library(zdos.user_api.Api, "USER") catch return .yes;
    var tw: [700]u16 = undefined;
    var cw: [64]u16 = undefined;
    _ = w.toWide(text, &tw);
    _ = w.toWide(title, &cw);
    const icon_question = 0x20;
    const r = user.?.MessageBoxW(hwnd, @ptrCast(&tw), @ptrCast(&cw), @as(UINT, if (cancel) w.MB_YESNOCANCEL else w.MB_YESNO) | icon_question);
    return switch (r) {
        w.IDYES => .yes,
        w.IDNO => .no,
        else => .cancel,
    };
}

// The operation in progress: its window, whether to ask, a Cancel
const Op = struct {
    hwnd: w.HWND,
    confirm: bool,
    all: bool = false, // "replace" said for one: asked again for the next
    cancelled: bool = false,
};

// One source onto its target: into a folder there, else onto the name
fn transfer(op_: *Op, op: UINT, from: []const u8, to_given: []const u8, flags: u16) bool {
    var tb: [600]u8 = undefined;
    var to = to_given;
    if (op != FO_RENAME and isDir(to)) to = join(&tb, to, std.fs.path.basenameWindows(from)) orelse return false;
    var nb: [600]u8 = undefined;
    if (flags & FOF_RENAMEONCOLLISION != 0) to = freeName(&nb, to);
    if (std.ascii.eqlIgnoreCase(from, to)) return true;
    // a file there: replaced only when the user says so:
    if (op_.confirm and exists(to) and !isDir(to)) {
        var mb: [700]u8 = undefined;
        const text = std.fmt.bufPrint(&mb, "The destination already has a file named \"{s}\".\n\nReplace it?", .{std.fs.path.basenameWindows(to)}) catch "Replace the file?";
        switch (ask(op_.hwnd, text, "Replace File", true)) {
            .yes => {},
            .no => return true,
            .cancel => {
                op_.cancelled = true;
                return true;
            },
        }
    }
    if (op == FO_COPY) return copyTree(from, to);
    if (zdos.move(from, to)) return true else |_| {}
    // another drive: copied, then the source deleted:
    if (exists(to) and op == FO_RENAME) return false;
    return copyTree(from, to) and remove(from);
}

// The 0-separated, 00-ended list's next name
fn nextName(comptime C: type, p: [*]const C, at: *usize, buf: []u8) ?[]const u8 {
    if (p[at.*] == 0) return null;
    var n: usize = 0;
    while (p[at.* + n] != 0) n += 1;
    const name = if (C == u16) w.fromWide(@ptrCast(p + at.*), @intCast(n), buf) else blk: {
        const m = @min(n, buf.len);
        @memcpy(buf[0..m], p[at.*..][0..m]);
        break :blk buf[0..m];
    };
    at.* += n + 1;
    return name;
}

fn fileOp(comptime C: type, op: *s.FileOp(C)) i32 {
    op.fAnyOperationsAborted = 0;
    const from = op.pFrom orelse return DE_INVALIDFILES;
    var at: usize = 0;
    var to_at: usize = 0;
    var to_buf: [600]u8 = undefined;
    var to: []const u8 = "";
    if (op.wFunc != FO_DELETE) {
        const t = op.pTo orelse return DE_INVALIDFILES;
        to = nextName(C, t, &to_at, &to_buf) orelse return DE_INVALIDFILES;
    }
    var failed = false;
    var run: Op = .{ .hwnd = op.hwnd, .confirm = op.fFlags & FOF_NOCONFIRMATION == 0 };
    // deleting: asked first, with what it is:
    if (op.wFunc == FO_DELETE and run.confirm) {
        var count: usize = 0;
        var first_buf: [600]u8 = undefined;
        var first: []const u8 = "";
        var at2: usize = 0;
        var nb2: [600]u8 = undefined;
        while (nextName(C, from, &at2, &nb2)) |name| {
            if (count == 0) {
                const n = @min(name.len, first_buf.len);
                @memcpy(first_buf[0..n], name[0..n]);
                first = first_buf[0..n];
            }
            count += 1;
        }
        var mb: [700]u8 = undefined;
        const text = if (count == 1)
            std.fmt.bufPrint(&mb, "Are you sure you want to permanently delete \"{s}\"?", .{std.fs.path.basenameWindows(first)}) catch "Delete it?"
        else
            std.fmt.bufPrint(&mb, "Are you sure you want to permanently delete these {d} items?", .{count}) catch "Delete them?";
        if (ask(op.hwnd, text, if (count == 1) "Delete File" else "Delete Multiple Items", false) != .yes) {
            op.fAnyOperationsAborted = 1;
            return 0;
        }
    }
    var nb: [600]u8 = undefined;
    while (nextName(C, from, &at, &nb)) |name| {
        if (run.cancelled) break;
        // a new target per source (FOF_MULTIDESTFILES):
        if (op.wFunc != FO_DELETE and op.fFlags & FOF_MULTIDESTFILES != 0 and at > name.len + 1) {
            if (nextName(C, op.pTo.?, &to_at, &to_buf)) |t| to = t;
        }
        const base = std.fs.path.basenameWindows(name);
        if (std.mem.indexOfAny(u8, base, "*?") == null) {
            if (!exists(name)) {
                failed = true;
                continue;
            }
            const ok = if (op.wFunc == FO_DELETE) remove(name) else transfer(&run, op.wFunc, name, to, op.fFlags);
            if (!ok) failed = true;
            continue;
        }
        // wildcards: the folder's names that match:
        const dir = std.fs.path.dirnameWindows(name) orelse ".";
        const d = zdos.openDir(dir) catch {
            failed = true;
            continue;
        };
        defer d.close();
        var e: zdos.DirEntry = undefined;
        while (d.next(&e) catch false) {
            const n = e.name();
            if (std.mem.eql(u8, n, ".") or std.mem.eql(u8, n, "..") or !matches(base, n)) continue;
            if (e.is_dir and op.fFlags & (FOF_FILESONLY | FOF_NORECURSION) != 0) continue;
            var pb: [600]u8 = undefined;
            const p = join(&pb, dir, n) orelse continue;
            const ok = if (op.wFunc == FO_DELETE) remove(p) else transfer(&run, op.wFunc, p, to, op.fFlags);
            if (!ok) failed = true;
        }
    }
    if (run.cancelled) op.fAnyOperationsAborted = 1;
    return if (failed) DE_ACCESSDENIED else 0;
}

pub fn SHFileOperationW(op: ?*s.SHFILEOPSTRUCTW) callconv(cc) i32 {
    return fileOp(u16, op orelse return DE_INVALIDFILES);
}

pub fn SHFileOperationA(op: ?*s.SHFILEOPSTRUCTA) callconv(cc) i32 {
    return fileOp(u8, op orelse return DE_INVALIDFILES);
}

// FILE INFORMATION

const SHGFI_ICON = 0x100;
const SHGFI_DISPLAYNAME = 0x200;
const SHGFI_TYPENAME = 0x400;
const SHGFI_ATTRIBUTES = 0x800;
const SHGFI_ICONLOCATION = 0x1000;
const SHGFI_EXETYPE = 0x2000;
const SHGFI_SYSICONINDEX = 0x4000;
const SHGFI_SMALLICON = 0x1;
const SHGFI_SHELLICONSIZE = 0x4;
const SHGFI_PIDL = 0x8;
const SHGFI_USEFILEATTRIBUTES = 0x10;
const FILE_ATTRIBUTE_DIRECTORY = 0x10;
const SFGAO_FOLDER: u32 = 0x20000000;
const SFGAO_FILESYSTEM: u32 = 0x40000000;
const SFGAO_HASSUBFOLDER: u32 = 0x80000000;
const SFGAO_STREAM: u32 = 0x00400000;
const SFGAO_CANCOPY: u32 = 0x1;
const SFGAO_CANMOVE: u32 = 0x2;
const SFGAO_CANRENAME: u32 = 0x10;
const SFGAO_CANDELETE: u32 = 0x20;

// THE SYSTEM IMAGE LIST: the desktop's pictures (as Files draws
// them), small and large, in the theme's colours: 0 a file, 1 a
// folder, 2 a program, 3 a drive

const icon_file = 0;
const icon_folder = 1;
const icon_program = 2;
const icon_drive = 3;

var lists = [2]usize{ 0, 0 };

// The light theme when windows are light (GDI's COLOR_WINDOW)
fn theme() *const zdos.gdi.Theme {
    const g = core.G() orelse return &zdos.gdi.dark;
    const c = g.zdos_gdi_sys_color(w.COLOR_WINDOW);
    const lum = (c & 0xFF) + ((c >> 8) & 0xFF) + ((c >> 16) & 0xFF);
    return if (lum > 384) &zdos.gdi.light else &zdos.gdi.dark;
}

// kind at size x size: drawn over black and over white, the two giving
// each pixel's cover; the picture where it's half covered or more
fn picture(size: i32, kind: zdos.gdi.icons.Kind, px: []u32, mask: []u32) void {
    const n: usize = @intCast(size * size);
    var black: [64 * 64]u32 = undefined;
    var white: [64 * 64]u32 = undefined;
    const t = theme();
    for ([_]*[64 * 64]u32{ &black, &white }, [_]u32{ 0, 0xFFFFFF }) |buf, bg| {
        @memset(buf[0..n], bg);
        var sf: zdos.gdi.Surface = .{ .pixels = buf, .width = size, .height = size, .stride = size };
        var clip = zdos.gdi.Region.init(zdos.allocator);
        defer clip.deinit();
        clip.set(sf.bounds()) catch return;
        var c = zdos.gdi.Canvas.init(&sf, &clip);
        zdos.gdi.icons.draw(&c, t, kind, zdos.gdi.Rect.xywh(0, 0, size, size).inset(@divFloor(size, 16)), false);
    }
    for (0..n) |k| {
        // cover: 255 less how much the white showed through (green):
        const gb: i32 = @intCast((black[k] >> 8) & 0xFF);
        const gw: i32 = @intCast((white[k] >> 8) & 0xFF);
        const cover = 255 - (gw - gb);
        if (cover >= 128) {
            // the colour over black, un-darkened by its cover:
            var out: u32 = 0;
            for (0..3) |ch| {
                const sh: u5 = @intCast(ch * 8);
                const v: i32 = @intCast((black[k] >> sh) & 0xFF);
                out |= @as(u32, @intCast(@min(255, @divTrunc(v * 255, cover)))) << sh;
            }
            px[k] = out;
            mask[k] = 0;
        } else {
            px[k] = 0;
            mask[k] = 0xFFFFFF; // white: transparent
        }
    }
}

// The system lists as IImageList: small ones (SHIL_SMALL,
// SHIL_SYSSMALL), else the large one (an extra large or jumbo
// asked for)
pub fn SHGetImageList(which: i32, riid: ?*const anyopaque, out: ?*?*anyopaque) callconv(cc) i32 {
    const o = out orelse return @bitCast(@as(u32, 0x80070057));
    o.* = null;
    if (which < 0 or which > 4) return @bitCast(@as(u32, 0x80070057));
    const comctl = core.C() orelse return @bitCast(@as(u32, 0x80004005));
    const h = systemList(which == 1 or which == 3);
    if (h == 0) return @bitCast(@as(u32, 0x80004005));
    return comctl.HIMAGELIST_QueryInterface(h, riid, o);
}

// Both system lists (FileIconInit's are ready already)
pub fn Shell_GetImageLists(large: ?*usize, small: ?*usize) callconv(cc) BOOL {
    if (large) |p| p.* = systemList(false);
    if (small) |p| p.* = systemList(true);
    return 1;
}

pub fn FileIconInit(_: BOOL) callconv(cc) BOOL {
    return @intFromBool(systemList(true) != 0 and systemList(false) != 0);
}

pub fn systemList(small: bool) usize {
    const i: usize = if (small) 0 else 1;
    if (lists[i] != 0) return lists[i];
    const comctl = core.C() orelse return 0;
    const gdi = core.G() orelse return 0;
    // 16 and 32 at 96 DPI, more on a scaled screen (up to 64):
    const dpi: i32 = if (zdos.library(zdos.user_api.Api, "USER")) |u| @intCast(u.GetDpiForSystem()) else |_| 96;
    const base: i32 = if (small) 16 else 32;
    const size: i32 = @min(64, @divTrunc(base * @max(dpi, 96), 96));
    // ILC_MASK | ILC_COLOR32:
    const h = comctl.ImageList_Create(size, size, 0x21, 4, 8);
    if (h == 0) return 0;
    var px: [64 * 64]u32 = undefined;
    var mask: [64 * 64]u32 = undefined;
    for ([_]zdos.gdi.icons.Kind{ .file, .folder, .program, .drive }) |kind| {
        picture(size, kind, &px, &mask);
        const bmp = gdi.CreateBitmap(size, size, 1, 32, &px);
        const msk = gdi.CreateBitmap(size, size, 1, 32, &mask);
        _ = comctl.ImageList_Add(h, bmp, msk);
        _ = gdi.DeleteObject(bmp);
        _ = gdi.DeleteObject(msk);
    }
    lists[i] = h;
    return h;
}

// A path's picture in the system list
fn iconOf(path: []const u8, dir: bool) i32 {
    // Computer, Network:
    if (std.mem.startsWith(u8, path, "::")) return icon_drive;
    if (path.len >= 2 and path.len <= 3 and path[1] == ':') return icon_drive;
    if (dir) return icon_folder;
    if (std.ascii.endsWithIgnoreCase(path, ".APP") or std.ascii.endsWithIgnoreCase(path, ".EXE")) return icon_program;
    return icon_file;
}

pub fn typeName(path: []const u8, dir: bool, buf: []u8) []const u8 {
    if (dir) return "File folder";
    const ext = std.fs.path.extension(path);
    if (ext.len <= 1) return "File";
    if (std.ascii.eqlIgnoreCase(ext, ".APP") or std.ascii.eqlIgnoreCase(ext, ".EXE")) return "Application";
    if (std.ascii.eqlIgnoreCase(ext, ".ZDL") or std.ascii.eqlIgnoreCase(ext, ".DLL")) return "Application extension";
    var up: [32]u8 = undefined;
    const e = ext[1..@min(ext.len, up.len)];
    for (e, 0..) |c, k| up[k] = std.ascii.toUpper(c);
    return std.fmt.bufPrint(buf, "{s} File", .{up[0..e.len]}) catch "File";
}

fn fileInfo(path: []const u8, attrs_in: u32, comptime T: type, out: ?*T, flags: UINT) usize {
    var dir = attrs_in & FILE_ATTRIBUTE_DIRECTORY != 0;
    if (folders.virtualName(path)) |_| return info(path, true, T, out, flags);
    if (flags & SHGFI_USEFILEATTRIBUTES == 0) {
        const st = zdos.stat(path) catch {
            // a drive's root: a folder:
            if (path.len >= 2 and path[1] == ':' and path.len <= 3) dir = true else return 0;
            return info(path, dir, T, out, flags);
        };
        dir = st.is_dir;
    }
    return info(path, dir, T, out, flags);
}

fn info(path: []const u8, dir: bool, comptime T: type, out: ?*T, flags: UINT) usize {
    const wide = T == s.SHFILEINFOW;
    const icon: i32 = iconOf(path, dir);
    if (out) |o| {
        if (flags & (SHGFI_ICON | SHGFI_SYSICONINDEX) != 0) o.iIcon = icon;
        if (flags & SHGFI_ICON != 0) o.hIcon = 1;
        if (flags & SHGFI_ATTRIBUTES != 0) {
            o.dwAttributes = SFGAO_FILESYSTEM | SFGAO_CANCOPY | SFGAO_CANMOVE | SFGAO_CANRENAME | SFGAO_CANDELETE;
            o.dwAttributes |= if (dir) SFGAO_FOLDER | SFGAO_HASSUBFOLDER else SFGAO_STREAM;
        }
        if (flags & SHGFI_DISPLAYNAME != 0) {
            const base = std.fs.path.basenameWindows(path);
            const name = folders.virtualName(path) orelse if (base.len == 0) path else base;
            if (wide) _ = w.toWide(name, &o.szDisplayName) else copyA(&o.szDisplayName, name);
        }
        if (flags & SHGFI_TYPENAME != 0) {
            var tb: [48]u8 = undefined;
            const t = typeName(path, dir, &tb);
            if (wide) _ = w.toWide(t, &o.szTypeName) else copyA(&o.szTypeName, t);
        }
    }
    if (flags & SHGFI_SYSICONINDEX != 0) return systemList(flags & SHGFI_SMALLICON != 0);
    if (flags & SHGFI_EXETYPE != 0) return if (std.ascii.endsWithIgnoreCase(path, ".APP") or std.ascii.endsWithIgnoreCase(path, ".EXE")) 0x4550 else 0;
    return 1;
}

fn copyA(out: []u8, t: []const u8) void {
    const n = @min(t.len, out.len - 1);
    @memcpy(out[0..n], t[0..n]);
    out[n] = 0;
}

pub fn SHGetFileInfoW(path: ?[*:0]const u16, attrs: u32, out: ?*s.SHFILEINFOW, size: UINT, flags: UINT) callconv(cc) usize {
    _ = size;
    var buf: [1024]u8 = undefined;
    const p = if (flags & SHGFI_PIDL != 0) folders.pathOfPidl(@ptrCast(path), &buf) orelse return 0 else w.fromWide(path orelse return 0, -1, &buf);
    return fileInfo(p, attrs, s.SHFILEINFOW, out, flags);
}

pub fn SHGetFileInfoA(path: ?[*:0]const u8, attrs: u32, out: ?*s.SHFILEINFOA, size: UINT, flags: UINT) callconv(cc) usize {
    _ = size;
    var buf: [1024]u8 = undefined;
    const p = if (flags & SHGFI_PIDL != 0) folders.pathOfPidl(@ptrCast(path), &buf) orelse return 0 else std.mem.span(path orelse return 0);
    return fileInfo(p, attrs, s.SHFILEINFOA, out, flags);
}

// ICONS IN FILES: shell32's (or SHELL.ZDL's) by Windows' numbers,
// as the system list's pictures (2, 15: a program; 3, 4: a folder;
// 5 to 12: drives; others a document); other files' aren't read yet

const shell_icons = 16;

pub fn kindOfShellIndex(i: i32) i32 {
    return switch (i) {
        2, 15 => icon_program,
        3, 4 => icon_folder,
        5...12 => icon_drive,
        else => icon_file,
    };
}

pub fn kindIcon(kind: i32, small: bool) HANDLE {
    const comctl = core.C() orelse return 0;
    const l = systemList(small);
    if (l == 0) return 0;
    return comctl.ImageList_GetIcon(l, kind, 0); // ILD_NORMAL
}

fn isShell(path: []const u8) bool {
    const base = std.fs.path.basename(path);
    return std.ascii.eqlIgnoreCase(base, "shell32.dll") or std.ascii.eqlIgnoreCase(base, "SHELL.ZDL");
}

pub fn extractEx(path: []const u8, index: i32, large: ?*HANDLE, small: ?*HANDLE, n: UINT) UINT {
    if (large) |p| p.* = 0;
    if (small) |p| p.* = 0;
    if (!isShell(path)) return 0;
    if (index == -1 and large == null and small == null) return shell_icons; // the count
    if (index < 0 or index >= shell_icons or n == 0) return 0;
    const kind = kindOfShellIndex(index);
    var got: UINT = 0;
    if (large) |p| {
        p.* = kindIcon(kind, false);
        if (p.* != 0) got = 1;
    }
    if (small) |p| {
        p.* = kindIcon(kind, true);
        if (p.* != 0 and got == 0) got = 1;
    }
    return got;
}

pub fn extract(path: []const u8, index: UINT) HANDLE {
    if (!isShell(path)) return 0;
    if (index == 0xFFFFFFFF) return shell_icons; // the count
    if (index >= shell_icons) return 0;
    return kindIcon(kindOfShellIndex(@intCast(index)), false);
}

pub fn ExtractIconExW(path: ?[*:0]const u16, index: i32, large: ?*HANDLE, small: ?*HANDLE, n: UINT) callconv(cc) UINT {
    var b: [600]u8 = undefined;
    return extractEx(w.fromWide(path orelse return 0, -1, &b), index, large, small, n);
}

pub fn ExtractIconW(_: HANDLE, path: ?[*:0]const u16, index: UINT) callconv(cc) HANDLE {
    var b: [600]u8 = undefined;
    return extract(w.fromWide(path orelse return 0, -1, &b), index);
}

// Nobody watches for changes here
pub fn SHChangeNotify(_: i32, _: UINT, _: ?*const anyopaque, _: ?*const anyopaque) callconv(cc) void {}

