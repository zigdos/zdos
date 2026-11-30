// MORE OF THE SHELL: ANSI forms of the folder chooser and
// ShellExecuteEx (on the W ones), stock icons (the system list's
// pictures), items of ID lists and known folders, free disk space;
// MPR's connections (none: drives are local).
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../shell.zig");
const folders = @import("folders.zig");
const files = @import("files.zig");
const browse = @import("browse.zig");
const dialogs = @import("dialogs.zig");
const s = zdos.shell_api;
const w = zdos.win32;
const cc = core.cc;
const BOOL = w.BOOL;
const UINT = w.UINT;
const HANDLE = w.HANDLE;
const HR = i32;

const S_OK = w.S_OK;
const E_FAIL = w.E_FAIL;
const E_INVALIDARG = w.E_INVALIDARG;
const E_OUTOFMEMORY = w.E_OUTOFMEMORY;

fn span(p: ?[*:0]const u8) ?[]const u8 {
    return if (p) |q| std.mem.span(q) else null;
}

// Text into buf as UTF-16 with its 0; null stays null
fn wide(p: ?[*:0]const u8, buf: []u16) ?[*:0]const u16 {
    const t = span(p) orelse return null;
    const n = w.toWide(t, buf[0 .. buf.len - 1]);
    buf[n] = 0;
    return @ptrCast(buf.ptr);
}

// THE FOLDER CHOOSER, ANSI: BROWSEINFOA's strings UTF-16 and back
const BROWSEINFOA = extern struct {
    hwndOwner: w.HWND,
    pidlRoot: ?*const anyopaque,
    pszDisplayName: ?[*]u8,
    lpszTitle: ?[*:0]const u8,
    ulFlags: UINT,
    lpfn: ?*anyopaque,
    lParam: w.LPARAM,
    iImage: i32,
};

pub fn SHBrowseForFolderA(info: ?*anyopaque) callconv(cc) ?*anyopaque {
    const i: *BROWSEINFOA = @ptrCast(@alignCast(info orelse return null));
    var title: [512]u16 = undefined;
    var name: [s.MAX_PATH]u16 = undefined;
    name[0] = 0;
    var wi: s.BROWSEINFOW = .{
        .hwndOwner = i.hwndOwner,
        .pidlRoot = i.pidlRoot,
        .pszDisplayName = &name,
        .lpszTitle = wide(i.lpszTitle, &title),
        .ulFlags = i.ulFlags,
        .lpfn = i.lpfn,
        .lParam = i.lParam,
        .iImage = 0,
    };
    const r = browse.SHBrowseForFolderW(&wi);
    i.iImage = wi.iImage;
    if (i.pszDisplayName) |out| {
        var nb: [s.MAX_PATH * 3]u8 = undefined;
        const t = w.fromWide(&name, -1, &nb);
        const n = @min(t.len, s.MAX_PATH - 1);
        @memcpy(out[0..n], t[0..n]);
        out[n] = 0;
    }
    return r;
}

// SHELLEXECUTEINFOA: as the W one, its strings ANSI
const SHELLEXECUTEINFOA = extern struct {
    cbSize: u32,
    fMask: u32,
    hwnd: w.HWND,
    lpVerb: ?[*:0]const u8,
    lpFile: ?[*:0]const u8,
    lpParameters: ?[*:0]const u8,
    lpDirectory: ?[*:0]const u8,
    nShow: i32,
    hInstApp: HANDLE,
    lpIDList: ?*anyopaque,
    lpClass: ?[*:0]const u8,
    hkeyClass: HANDLE,
    dwHotKey: u32,
    hIcon: HANDLE,
    hProcess: HANDLE,
};

pub fn ShellExecuteExA(info: ?*anyopaque) callconv(cc) BOOL {
    const i: *SHELLEXECUTEINFOA = @ptrCast(@alignCast(info orelse return 0));
    var vb: [32]u16 = undefined;
    var fb: [600]u16 = undefined;
    var pb: [1024]u16 = undefined;
    var db: [600]u16 = undefined;
    var kb: [128]u16 = undefined;
    var wi: s.SHELLEXECUTEINFOW = .{
        .cbSize = @sizeOf(s.SHELLEXECUTEINFOW),
        .fMask = i.fMask,
        .hwnd = i.hwnd,
        .lpVerb = wide(i.lpVerb, &vb),
        .lpFile = wide(i.lpFile, &fb),
        .lpParameters = wide(i.lpParameters, &pb),
        .lpDirectory = wide(i.lpDirectory, &db),
        .nShow = i.nShow,
        .hInstApp = 0,
        .lpIDList = i.lpIDList,
        .lpClass = wide(i.lpClass, &kb),
        .hkeyClass = i.hkeyClass,
        .dwHotKey = i.dwHotKey,
        .hIcon = i.hIcon,
        .hProcess = 0,
    };
    const r = core.ShellExecuteExW(&wi);
    i.hInstApp = wi.hInstApp;
    i.hProcess = wi.hProcess;
    return r;
}

// ICONS IN FILES, ANSI

pub fn ExtractIconExA(path: ?[*:0]const u8, index: i32, large: ?*HANDLE, small: ?*HANDLE, n: UINT) callconv(cc) UINT {
    return files.extractEx(span(path) orelse return 0, index, large, small, n);
}

pub fn ExtractIconA(_: HANDLE, path: ?[*:0]const u8, index: UINT) callconv(cc) HANDLE {
    return files.extract(span(path) orelse return 0, index);
}

// STOCK ICONS: SHSTOCKICONINFO (the icon, its place in the system
// list, its file and number there: SHELL.ZDL's, as shell32's); the
// SIIDs as a program, folders, drives or a document

const StockInfo = extern struct { cbSize: u32, hIcon: HANDLE, iSysImageIndex: i32, iIcon: i32, szPath: [s.MAX_PATH]u16 };
const SHGSI_ICON = 0x100;
const SHGSI_SYSICONINDEX = 0x4000;
const SHGSI_SMALLICON = 0x1;

// shell32's number for a SIID (the computer: a fixed drive's)
fn stockIndex(siid: i32) ?i32 {
    return switch (siid) {
        0...12 => siid,
        15, 94 => 8, // SIID_SERVER, SIID_DESKTOPPC
        16...93, 95...181 => 0,
        else => null,
    };
}

pub fn SHGetStockIconInfo(siid: i32, flags: u32, out: ?*anyopaque) callconv(cc) HR {
    const o: *StockInfo = @ptrCast(@alignCast(out orelse return E_INVALIDARG));
    if (o.cbSize != @sizeOf(StockInfo)) return E_INVALIDARG;
    const index = stockIndex(siid) orelse return E_INVALIDARG;
    const kind = files.kindOfShellIndex(index);
    o.hIcon = 0;
    o.iSysImageIndex = if (flags & SHGSI_SYSICONINDEX != 0) kind else -1;
    if (flags & SHGSI_ICON != 0) {
        o.hIcon = files.kindIcon(kind, flags & SHGSI_SMALLICON != 0);
        if (o.hIcon == 0) return E_FAIL;
    }
    o.iIcon = index;
    var pb: [64]u8 = undefined;
    var vb: [300]u8 = undefined;
    const spec = zdos.getVar("COMSPEC", &vb);
    const d: u8 = if (spec) |c| (if (c.len > 1 and c[1] == ':') c[0] else 'C') else 'C';
    const p = std.fmt.bufPrint(&pb, "{c}:\\LIBS\\SHELL.ZDL", .{d}) catch "C:\\LIBS\\SHELL.ZDL";
    const n = w.toWide(p, o.szPath[0 .. o.szPath.len - 1]);
    o.szPath[n] = 0;
    return S_OK;
}

// Root's (BUILTIN\\Administrators, as ADVAPI tells)
pub fn IsUserAnAdmin() callconv(cc) BOOL {
    var ids: @import("abi").Ids = undefined;
    zdos.table().programs.get_ids(&ids);
    return @intFromBool(ids.uid == 0);
}

// A known folder's path into path (cap units)
pub fn SHGetFolderPathEx(id: ?*const s.GUID, flags: u32, _: ?[*:0]const u16, path: ?[*]u16, cap: UINT) callconv(cc) HR {
    const out = path orelse return E_INVALIDARG;
    var got: ?[*:0]u16 = null;
    const r = folders.SHGetKnownFolderPath(id, flags, 0, &got);
    if (r != S_OK) return r;
    defer if (core.O()) |ole| ole.CoTaskMemFree(@ptrCast(got));
    const n = std.mem.len(got.?);
    if (n + 1 > cap) return @bitCast(@as(u32, 0x8007007A)); // ERROR_INSUFFICIENT_BUFFER
    @memcpy(out[0 .. n + 1], got.?[0 .. n + 1]);
    return S_OK;
}

// ITEMS: of an ID list (its path), a known folder's ID list

pub fn SHCreateItemFromIDList(pidl: ?*const anyopaque, id: ?*const s.GUID, out: ?*?*anyopaque) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    var b: [s.MAX_PATH * 3]u8 = undefined;
    const p = folders.pathOfPidl(pidl, &b) orelse return E_INVALIDARG;
    var wb: [s.MAX_PATH + 1]u16 = undefined;
    const n = w.toWide(p, wb[0..s.MAX_PATH]);
    wb[n] = 0;
    return dialogs.SHCreateItemFromParsingName(@ptrCast(&wb), null, id, o);
}

// An object's ID list: an IPersistIDList's, else an IShellItem's
// file system path
pub fn SHGetIDListFromObject(obj: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    const unk = obj orelse return E_INVALIDARG;
    const Vt = extern struct {
        qi: *const fn (*anyopaque, *const s.GUID, *?*anyopaque) callconv(cc) HR,
        add: *const fn (*anyopaque) callconv(cc) u32,
        release: *const fn (*anyopaque) callconv(cc) u32,
        m3: *const fn (*anyopaque, *anyopaque) callconv(cc) HR,
        m4: *const fn (*anyopaque, *anyopaque) callconv(cc) HR,
        m5: *const fn (*anyopaque, u32, *?[*:0]u16) callconv(cc) HR,
    };
    const vt = struct {
        fn of(p: *anyopaque) *const Vt {
            return @as(*const *const Vt, @ptrCast(@alignCast(p))).*;
        }
    }.of;
    // IPersistIDList: GetIDList (its 5th) gives the list:
    const iid_persist: s.GUID = .{ .Data1 = 0x1079acfc, .Data2 = 0x29bd, .Data3 = 0x11d3, .Data4 = .{ 0x8e, 0x0d, 0x00, 0xc0, 0x4f, 0x68, 0x37, 0xd5 } };
    var p: ?*anyopaque = null;
    if (vt(unk).qi(unk, &iid_persist, &p) == S_OK) if (p) |pl| {
        defer _ = vt(pl).release(pl);
        const get: *const fn (*anyopaque, *?*anyopaque) callconv(cc) HR = @ptrCast(vt(pl).m4);
        return get(pl, o);
    };
    const iid_item: s.GUID = .{ .Data1 = 0x43826d1e, .Data2 = 0xe718, .Data3 = 0x42ee, .Data4 = .{ 0xbc, 0x55, 0xa1, 0xe2, 0x61, 0xc3, 0x7b, 0xfe } };
    var it: ?*anyopaque = null;
    if (vt(unk).qi(unk, &iid_item, &it) != S_OK or it == null) return E_INVALIDARG;
    defer _ = vt(it.?).release(it.?);
    var name: ?[*:0]u16 = null;
    // GetDisplayName(SIGDN_FILESYSPATH):
    const r = vt(it.?).m5(it.?, 0x80058000, &name);
    if (r != S_OK) return r;
    defer if (core.O()) |ole| ole.CoTaskMemFree(@ptrCast(name));
    var b: [s.MAX_PATH * 3]u8 = undefined;
    const t = w.fromWide(name.?, -1, &b);
    o.* = folders.pidlOf(t) orelse return E_OUTOFMEMORY;
    return S_OK;
}

pub fn SHGetKnownFolderIDList(id: ?*const s.GUID, flags: u32, token: HANDLE, out: ?*?*anyopaque) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    var path: ?[*:0]u16 = null;
    const r = folders.SHGetKnownFolderPath(id, flags, token, &path);
    if (r != S_OK) return r;
    var b: [s.MAX_PATH * 3]u8 = undefined;
    const t = w.fromWide(path.?, -1, &b);
    if (core.O()) |ole| ole.CoTaskMemFree(@ptrCast(path));
    o.* = folders.pidlOf(t) orelse return E_OUTOFMEMORY;
    return S_OK;
}

// The notification area's icons are hidden (Shell_NotifyIcon): no place
pub fn Shell_NotifyIconGetRect(_: ?*const anyopaque, rect: ?*anyopaque) callconv(cc) HR {
    _ = rect orelse return E_INVALIDARG;
    return E_FAIL;
}

// FREE SPACE: KERNEL's GetDiskFreeSpaceEx
pub fn SHGetDiskFreeSpaceExW(dir: ?[*:0]const u16, avail: ?*u64, total: ?*u64, free: ?*u64) callconv(cc) BOOL {
    const k = core.K() orelse return 0;
    return k.GetDiskFreeSpaceExW(dir, avail, total, free);
}

pub fn SHGetDiskFreeSpaceExA(dir: ?[*:0]const u8, avail: ?*u64, total: ?*u64, free: ?*u64) callconv(cc) BOOL {
    var b: [600]u16 = undefined;
    return SHGetDiskFreeSpaceExW(wide(dir, &b), avail, total, free);
}

// MPR'S CONNECTIONS: every drive is local (ERROR_NOT_CONNECTED), no
// network to connect to

const ERROR_BAD_DEVICE = 1200;
const ERROR_NOT_CONNECTED = 2250;
const ERROR_NO_NETWORK = 1222;
const ERROR_INVALID_PARAMETER = 87;

// "X:" (a drive) or a UNC path's
fn connection(local: ?[]const u8) u32 {
    const t = local orelse return ERROR_INVALID_PARAMETER;
    if (t.len >= 2 and std.ascii.isAlphabetic(t[0]) and t[1] == ':') return ERROR_NOT_CONNECTED;
    return ERROR_BAD_DEVICE;
}

pub fn WNetGetConnectionW(local: ?[*:0]const u16, _: ?[*]u16, len: ?*u32) callconv(cc) u32 {
    if (len == null) return ERROR_INVALID_PARAMETER;
    var b: [600]u8 = undefined;
    return connection(if (local) |p| w.fromWide(p, -1, &b) else null);
}

pub fn WNetGetConnectionA(local: ?[*:0]const u8, _: ?[*]u8, len: ?*u32) callconv(cc) u32 {
    if (len == null) return ERROR_INVALID_PARAMETER;
    return connection(span(local));
}

// A path's network name: local paths have none
pub fn WNetGetUniversalNameW(local: ?[*:0]const u16, _: u32, _: ?*anyopaque, len: ?*u32) callconv(cc) u32 {
    if (len == null) return ERROR_INVALID_PARAMETER;
    var b: [600]u8 = undefined;
    return connection(if (local) |p| w.fromWide(p, -1, &b) else null);
}

pub fn WNetGetUniversalNameA(local: ?[*:0]const u8, _: u32, _: ?*anyopaque, len: ?*u32) callconv(cc) u32 {
    if (len == null) return ERROR_INVALID_PARAMETER;
    return connection(span(local));
}

pub fn WNetAddConnection2A(_: ?*anyopaque, _: ?[*:0]const u8, _: ?[*:0]const u8, _: u32) callconv(cc) u32 {
    return ERROR_NO_NETWORK;
}

pub fn WNetAddConnection3W(_: w.HWND, _: ?*anyopaque, _: ?[*:0]const u16, _: ?[*:0]const u16, _: u32) callconv(cc) u32 {
    return ERROR_NO_NETWORK;
}

pub fn WNetCancelConnection2A(_: ?[*:0]const u8, _: u32, _: BOOL) callconv(cc) u32 {
    return ERROR_NOT_CONNECTED;
}

pub fn WNetGetUserW(_: ?[*:0]const u16, out: ?[*]u16, len: ?*u32) callconv(cc) u32 {
    const l = len orelse return ERROR_INVALID_PARAMETER;
    var b: [128]u8 = undefined;
    const name = zdos.getVar("USER", &b) orelse "root";
    var wb: [128]u16 = undefined;
    const n = w.toWide(name, &wb);
    if (out == null or l.* <= n) {
        l.* = @intCast(n + 1);
        return 234; // ERROR_MORE_DATA
    }
    @memcpy(out.?[0..n], wb[0..n]);
    out.?[n] = 0;
    return 0;
}

pub fn WNetGetResourceInformationA(_: ?*anyopaque, _: ?*anyopaque, _: ?*u32, system: ?*?[*]u8) callconv(cc) u32 {
    if (system) |p| p.* = null;
    return ERROR_NO_NETWORK;
}

pub fn WNetGetResourceParentA(_: ?*anyopaque, _: ?*anyopaque, _: ?*u32) callconv(cc) u32 {
    return ERROR_NO_NETWORK;
}

// SHDefExtractIcon: ExtractIconEx's icons, at their own sizes (the
// size asked is taken as a hint); S_FALSE: the file has none there
pub fn SHDefExtractIconW(path: ?[*:0]const u16, index: i32, _: UINT, large: ?*HANDLE, small: ?*HANDLE, _: UINT) callconv(cc) HR {
    if (path == null) return E_INVALIDARG;
    if (large) |p| p.* = 0;
    if (small) |p| p.* = 0;
    const n = files.ExtractIconExW(path, index, large, small, 1);
    if (n == 0xFFFFFFFF) return E_FAIL;
    return if (n == 0) 1 else S_OK; // S_FALSE
}

pub fn SHDefExtractIconA(path: ?[*:0]const u8, index: i32, flags: UINT, large: ?*HANDLE, small: ?*HANDLE, size: UINT) callconv(cc) HR {
    const p = path orelse return E_INVALIDARG;
    var b: [260]u16 = undefined;
    _ = w.toWide(std.mem.span(p), &b);
    return SHDefExtractIconW(@ptrCast(&b), index, flags, large, small, size);
}
