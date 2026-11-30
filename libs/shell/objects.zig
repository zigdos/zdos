// THE SHELL'S FOLDER OBJECTS: IShellFolder for the desktop and
// folders on the drives, IContextMenu for their items with Open
// and Properties (a message box with what Windows' sheet tells:
// type, place, size, dates, attributes). An item's ID list holds
// its whole path (folders.pidlOf): a child's list works in any folder.
// No listing (EnumObjects), no views, no renaming here.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const core = @import("../shell.zig");
const folders = @import("folders.zig");
const files = @import("files.zig");
const w = zdos.win32;
const s = zdos.shell_api;
const cc = w.cc;
const GUID = s.GUID;
const HR = i32;
const UINT = w.UINT;
const HWND = w.HWND;
const a = zdos.allocator;

const S_OK = w.S_OK;
const S_FALSE = w.S_FALSE;
const E_NOTIMPL = w.E_NOTIMPL;
const E_NOINTERFACE = w.E_NOINTERFACE;
const E_FAIL = w.E_FAIL;
const E_INVALIDARG = w.E_INVALIDARG;
const E_OUTOFMEMORY = w.E_OUTOFMEMORY;
// HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND)
const NOT_FOUND: HR = @bitCast(@as(u32, 0x80070002));

fn iid(x: u32, b: u16, c: u16, d: [8]u8) GUID {
    return .{ .Data1 = x, .Data2 = b, .Data3 = c, .Data4 = d };
}
const ole_tail = [8]u8{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 };
const IID_IUnknown = iid(0, 0, 0, ole_tail);
const IID_IShellFolder = iid(0x000214E6, 0, 0, ole_tail);
const IID_IContextMenu = iid(0x000214E4, 0, 0, ole_tail);

const same = w.sameGuid;

// PATHS

fn isRoot(p: []const u8) bool {
    return p.len <= 3 and p.len >= 2 and p[1] == ':';
}

// "C:\A\" as "C:\A", "C:" as "C:\"; / as \
fn tidy(buf: []u8, p: []const u8) ?[]const u8 {
    if (p.len + 1 > buf.len) return null;
    var n: usize = 0;
    for (p) |c| {
        buf[n] = if (c == '/') '\\' else c;
        n += 1;
    }
    while (n > 3 and buf[n - 1] == '\\') n -= 1;
    if (n == 2 and buf[1] == ':') {
        buf[2] = '\\';
        n = 3;
    }
    return buf[0..n];
}

fn exists(p: []const u8) bool {
    if (folders.virtualName(p) != null or isRoot(p)) return true;
    _ = zdos.stat(p) catch return false;
    return true;
}

fn isDir(p: []const u8) bool {
    if (folders.virtualName(p) != null or isRoot(p)) return true;
    const st = zdos.stat(p) catch return false;
    return st.is_dir;
}

fn baseName(p: []const u8) []const u8 {
    if (folders.virtualName(p)) |v| return v;
    if (isRoot(p)) return p;
    const i = std.mem.lastIndexOfScalar(u8, p, '\\') orelse return p;
    return p[i + 1 ..];
}

fn parentOf(p: []const u8) []const u8 {
    const i = std.mem.lastIndexOfScalar(u8, p, '\\') orelse return "";
    return if (i <= 2) p[0 .. i + 1] else p[0..i];
}

// ISHELLFOLDER

const Folder = extern struct {
    vtbl: *const FolderVtbl,
    refs: u32,
    len: u16,
    path: [600]u8, // "": the desktop

    fn at(self: *const Folder) []const u8 {
        return self.path[0..self.len];
    }
};

const P = ?*anyopaque;
const FolderVtbl = extern struct {
    QueryInterface: *const fn (*Folder, ?*const GUID, ?*P) callconv(cc) HR,
    AddRef: *const fn (*Folder) callconv(cc) u32,
    Release: *const fn (*Folder) callconv(cc) u32,
    ParseDisplayName: *const fn (*Folder, HWND, P, ?[*:0]const u16, ?*u32, ?*P, ?*u32) callconv(cc) HR,
    EnumObjects: *const fn (*Folder, HWND, u32, ?*P) callconv(cc) HR,
    BindToObject: *const fn (*Folder, P, P, ?*const GUID, ?*P) callconv(cc) HR,
    BindToStorage: *const fn (*Folder, P, P, ?*const GUID, ?*P) callconv(cc) HR,
    CompareIDs: *const fn (*Folder, isize, P, P) callconv(cc) HR,
    CreateViewObject: *const fn (*Folder, HWND, ?*const GUID, ?*P) callconv(cc) HR,
    GetAttributesOf: *const fn (*Folder, UINT, ?[*]const P, ?*u32) callconv(cc) HR,
    GetUIObjectOf: *const fn (*Folder, HWND, UINT, ?[*]const P, ?*const GUID, ?*UINT, ?*P) callconv(cc) HR,
    GetDisplayNameOf: *const fn (*Folder, P, u32, ?*anyopaque) callconv(cc) HR,
    SetNameOf: *const fn (*Folder, HWND, P, ?[*:0]const u16, u32, ?*P) callconv(cc) HR,
};

fn newFolder(path: []const u8) ?*Folder {
    if (path.len > 600) return null;
    const f = a.create(Folder) catch return null;
    f.* = .{ .vtbl = &folder_vtbl, .refs = 1, .len = @intCast(path.len), .path = undefined };
    @memcpy(f.path[0..path.len], path);
    return f;
}

const folder_impl = struct {
    fn query(self: *Folder, id: ?*const GUID, out: ?*P) callconv(cc) HR {
        const o = out orelse return E_INVALIDARG;
        if (same(id, IID_IUnknown) or same(id, IID_IShellFolder)) {
            self.refs += 1;
            o.* = self;
            return S_OK;
        }
        o.* = null;
        return E_NOINTERFACE;
    }
    fn addRef(self: *Folder) callconv(cc) u32 {
        self.refs += 1;
        return self.refs;
    }
    fn release(self: *Folder) callconv(cc) u32 {
        self.refs -= 1;
        const left = self.refs;
        if (left == 0) a.destroy(self);
        return left;
    }
    // A name in the folder (the desktop: any path) to its list
    fn parse(self: *Folder, _: HWND, _: P, name: ?[*:0]const u16, eaten: ?*u32, out: ?*P, attrs: ?*u32) callconv(cc) HR {
        const o = out orelse return E_INVALIDARG;
        o.* = null;
        const nw = name orelse return E_INVALIDARG;
        var nb: [600]u8 = undefined;
        var n = w.fromWide(nw, -1, &nb);
        // the desktop's empty name, Computer (Windows' "This PC"):
        if (n.len == 0) {
            if (self.len != 0) return E_INVALIDARG;
            o.* = folders.pidlOf(folders.computer) orelse return E_OUTOFMEMORY;
            if (eaten) |e| e.* = 0;
            return S_OK;
        }
        // a drive's letter alone ("C:"), its root:
        var rb: [3]u8 = undefined;
        if (n.len == 2 and n[1] == ':') {
            rb = .{ n[0], ':', '\\' };
            n = &rb;
        }
        var jb: [1200]u8 = undefined;
        const joined = if (self.len == 0 or (n.len >= 2 and n[1] == ':') or std.mem.startsWith(u8, n, "::"))
            n
        else
            std.fmt.bufPrint(&jb, "{s}{s}{s}", .{ self.at(), if (self.at()[self.len - 1] == '\\') "" else "\\", n }) catch return E_INVALIDARG;
        var tb: [600]u8 = undefined;
        const p = tidy(&tb, joined) orelse return E_INVALIDARG;
        if (!exists(p)) return NOT_FOUND;
        o.* = folders.pidlOf(p) orelse return E_OUTOFMEMORY;
        if (eaten) |e| e.* = @intCast(std.mem.len(nw));
        if (attrs) |at| at.* &= attributesOf(p);
        return S_OK;
    }
    fn enumObjects(_: *Folder, _: HWND, _: u32, out: ?*P) callconv(cc) HR {
        if (out) |o| o.* = null;
        return E_NOTIMPL;
    }
    fn bind(_: *Folder, pidl: P, _: P, id: ?*const GUID, out: ?*P) callconv(cc) HR {
        const o = out orelse return E_INVALIDARG;
        o.* = null;
        if (!same(id, IID_IShellFolder)) return E_NOINTERFACE;
        var buf: [600]u8 = undefined;
        const p = folders.pathOfPidl(pidl, &buf) orelse return E_INVALIDARG;
        // Computer, a folder of the drives (their names full paths):
        if (!isDir(p) and !std.mem.eql(u8, p, folders.computer)) return E_INVALIDARG;
        o.* = newFolder(p) orelse return E_OUTOFMEMORY;
        return S_OK;
    }
    fn bindStorage(_: *Folder, _: P, _: P, _: ?*const GUID, out: ?*P) callconv(cc) HR {
        if (out) |o| o.* = null;
        return E_NOTIMPL;
    }
    // By path, without case: the code in the low 16 bits
    fn compare(_: *Folder, _: isize, p1: P, p2: P) callconv(cc) HR {
        var b1: [600]u8 = undefined;
        var b2: [600]u8 = undefined;
        const x = folders.pathOfPidl(p1, &b1) orelse return E_INVALIDARG;
        const y = folders.pathOfPidl(p2, &b2) orelse return E_INVALIDARG;
        const r: i16 = switch (std.ascii.orderIgnoreCase(x, y)) {
            .lt => -1,
            .eq => 0,
            .gt => 1,
        };
        return @as(i32, @as(u16, @bitCast(r)));
    }
    fn view(_: *Folder, _: HWND, _: ?*const GUID, out: ?*P) callconv(cc) HR {
        if (out) |o| o.* = null;
        return E_NOTIMPL;
    }
    fn attributes(_: *Folder, n: UINT, items: ?[*]const P, inout: ?*u32) callconv(cc) HR {
        const io = inout orelse return E_INVALIDARG;
        const list = items orelse return E_INVALIDARG;
        var all: u32 = 0xFFFFFFFF;
        for (list[0..n]) |pidl| {
            var buf: [600]u8 = undefined;
            const p = folders.pathOfPidl(pidl, &buf) orelse return E_INVALIDARG;
            all &= attributesOf(p);
        }
        io.* &= all;
        return S_OK;
    }
    fn uiObject(_: *Folder, hwnd: HWND, n: UINT, items: ?[*]const P, id: ?*const GUID, _: ?*UINT, out: ?*P) callconv(cc) HR {
        const o = out orelse return E_INVALIDARG;
        o.* = null;
        if (!same(id, IID_IContextMenu)) return E_NOINTERFACE;
        const list = items orelse return E_INVALIDARG;
        if (n == 0) return E_INVALIDARG;
        const m = newMenu(hwnd, list[0..n]) orelse return E_OUTOFMEMORY;
        o.* = m;
        return S_OK;
    }
    // STRRET: STRRET_WSTR, a string in COM's memory
    fn displayName(_: *Folder, pidl: P, flags: u32, out: ?*anyopaque) callconv(cc) HR {
        const r: [*]u8 = @ptrCast(out orelse return E_INVALIDARG);
        var buf: [600]u8 = undefined;
        const p = folders.pathOfPidl(pidl, &buf) orelse return E_INVALIDARG;
        const parsing = flags & 0x8000 != 0; // SHGDN_FORPARSING
        const in_folder = flags & 0x1 != 0; // SHGDN_INFOLDER
        const t = if (parsing and !in_folder) p else baseName(p);
        const ole = core.O() orelse return E_FAIL;
        const mem: [*]u16 = @ptrCast(@alignCast(ole.CoTaskMemAlloc((t.len + 1) * 2) orelse return E_OUTOFMEMORY));
        const k = w.toWide(t, mem[0 .. t.len + 1]);
        mem[k] = 0;
        std.mem.writeInt(u32, r[0..4], 0, .little); // STRRET_WSTR
        @as(*align(1) usize, @ptrCast(r + @sizeOf(usize))).* = @intFromPtr(mem);
        return S_OK;
    }
    fn setName(_: *Folder, _: HWND, _: P, _: ?[*:0]const u16, _: u32, out: ?*P) callconv(cc) HR {
        if (out) |o| o.* = null;
        return E_NOTIMPL;
    }
};

const folder_vtbl = FolderVtbl{
    .QueryInterface = folder_impl.query,
    .AddRef = folder_impl.addRef,
    .Release = folder_impl.release,
    .ParseDisplayName = folder_impl.parse,
    .EnumObjects = folder_impl.enumObjects,
    .BindToObject = folder_impl.bind,
    .BindToStorage = folder_impl.bindStorage,
    .CompareIDs = folder_impl.compare,
    .CreateViewObject = folder_impl.view,
    .GetAttributesOf = folder_impl.attributes,
    .GetUIObjectOf = folder_impl.uiObject,
    .GetDisplayNameOf = folder_impl.displayName,
    .SetNameOf = folder_impl.setName,
};

const SFGAO_CANCOPY = 0x1;
const SFGAO_CANMOVE = 0x2;
const SFGAO_CANRENAME = 0x10;
const SFGAO_CANDELETE = 0x20;
const SFGAO_HASPROPSHEET = 0x40;
const SFGAO_READONLY = 0x40000;
const SFGAO_HIDDEN = 0x80000;
const SFGAO_FILESYSANCESTOR = 0x10000000;
const SFGAO_FOLDER = 0x20000000;
const SFGAO_FILESYSTEM = 0x40000000;
const SFGAO_HASSUBFOLDER = 0x80000000;

fn attributesOf(p: []const u8) u32 {
    if (folders.virtualName(p) != null) return SFGAO_FOLDER | SFGAO_HASSUBFOLDER | SFGAO_FILESYSANCESTOR;
    if (isRoot(p)) return SFGAO_FOLDER | SFGAO_HASSUBFOLDER | SFGAO_FILESYSANCESTOR | SFGAO_FILESYSTEM | SFGAO_HASPROPSHEET;
    var r: u32 = SFGAO_FILESYSTEM | SFGAO_CANCOPY | SFGAO_CANMOVE | SFGAO_CANRENAME | SFGAO_CANDELETE | SFGAO_HASPROPSHEET;
    const st = zdos.stat(p) catch return r;
    if (st.is_dir) r |= SFGAO_FOLDER | SFGAO_HASSUBFOLDER | SFGAO_FILESYSANCESTOR;
    if (st.attrs & abi.Attr.read_only != 0) r |= SFGAO_READONLY;
    if (st.attrs & abi.Attr.hidden != 0) r |= SFGAO_HIDDEN;
    return r;
}

pub fn SHGetDesktopFolder(out: ?*P) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = newFolder("") orelse return E_OUTOFMEMORY;
    return S_OK;
}

// ICONTEXTMENU: Open, Properties

const max_items = 256;

const Menu = extern struct {
    vtbl: *const MenuVtbl,
    refs: u32,
    n: u32,
    hwnd: HWND,
    paths: [max_items]?[*:0]u8,
};

const MenuVtbl = extern struct {
    QueryInterface: *const fn (*Menu, ?*const GUID, ?*P) callconv(cc) HR,
    AddRef: *const fn (*Menu) callconv(cc) u32,
    Release: *const fn (*Menu) callconv(cc) u32,
    QueryContextMenu: *const fn (*Menu, w.HANDLE, UINT, UINT, UINT, UINT) callconv(cc) HR,
    InvokeCommand: *const fn (*Menu, ?*const anyopaque) callconv(cc) HR,
    GetCommandString: *const fn (*Menu, usize, UINT, ?*UINT, ?[*]u8, UINT) callconv(cc) HR,
};

fn newMenu(hwnd: HWND, items: []const P) ?*Menu {
    const m = a.create(Menu) catch return null;
    m.* = .{ .vtbl = &menu_vtbl, .refs = 1, .n = 0, .hwnd = hwnd, .paths = @splat(null) };
    for (items[0..@min(items.len, max_items)]) |pidl| {
        var buf: [600]u8 = undefined;
        const p = folders.pathOfPidl(pidl, &buf) orelse continue;
        m.paths[m.n] = (a.dupeZ(u8, p) catch break).ptr;
        m.n += 1;
    }
    return m;
}

const verbs = [_][]const u8{ "open", "properties" };
const labels = [_][]const u8{ "&Open", "P&roperties" };
const helps = [_][]const u8{ "Opens the item", "Shows the item's properties" };

var user: ?*const zdos.user_api.Api = null;

fn U() ?*const zdos.user_api.Api {
    if (user == null) user = zdos.library(zdos.user_api.Api, "USER") catch null;
    return user;
}

const menu_impl = struct {
    fn query(self: *Menu, id: ?*const GUID, out: ?*P) callconv(cc) HR {
        const o = out orelse return E_INVALIDARG;
        if (same(id, IID_IUnknown) or same(id, IID_IContextMenu)) {
            self.refs += 1;
            o.* = self;
            return S_OK;
        }
        o.* = null;
        return E_NOINTERFACE;
    }
    fn addRef(self: *Menu) callconv(cc) u32 {
        self.refs += 1;
        return self.refs;
    }
    fn release(self: *Menu) callconv(cc) u32 {
        self.refs -= 1;
        const left = self.refs;
        if (left == 0) {
            for (self.paths[0..self.n]) |p| if (p) |x| a.free(std.mem.span(x));
            a.destroy(self);
        }
        return left;
    }
    // The items at index, ids first, first + 1; the count (S_OK's code)
    fn queryMenu(_: *Menu, menu: w.HANDLE, index: UINT, first: UINT, last: UINT, flags: UINT) callconv(cc) HR {
        const u = U() orelse return 0;
        const CMF_DEFAULTONLY = 0x1;
        const count: UINT = if (flags & CMF_DEFAULTONLY != 0) 1 else 2;
        var added: UINT = 0;
        const MF_BYPOSITION = 0x400;
        while (added < count and first + added <= last) : (added += 1) {
            var lw: [32]u16 = undefined;
            const k = w.toWide(labels[added], &lw);
            lw[k] = 0;
            _ = u.InsertMenuW(menu, index + added, MF_BYPOSITION, first + added, @ptrCast(&lw));
        }
        if (added > 0) _ = u.SetMenuDefaultItem(menu, first, 0);
        return @intCast(added);
    }
    // CMINVOKECOMMANDINFO: cbSize, fMask, hwnd, lpVerb (an offset when
    // its high word is 0, else a verb's name)
    fn invoke(self: *Menu, info_: ?*const anyopaque) callconv(cc) HR {
        const ci: [*]const u8 = @ptrCast(info_ orelse return E_INVALIDARG);
        const hwnd = @as(*align(1) const usize, @ptrCast(ci + 8)).*;
        const verb_at = 8 + @sizeOf(usize);
        const verb = @as(*align(1) const usize, @ptrCast(ci + verb_at)).*;
        const which: usize = if (verb >> 16 == 0) verb else blk: {
            const name = std.mem.span(@as([*:0]const u8, @ptrFromInt(verb)));
            for (verbs, 0..) |v, i| if (std.ascii.eqlIgnoreCase(v, name)) break :blk i;
            return E_INVALIDARG;
        };
        const owner = if (hwnd != 0) hwnd else self.hwnd;
        switch (which) {
            0 => for (self.paths[0..self.n]) |p| if (p) |x| {
                _ = core.open(std.mem.span(x));
            },
            1 => properties(owner, self),
            else => return E_INVALIDARG,
        }
        return S_OK;
    }
    // GCS_VERBA 0, GCS_HELPTEXTA 1, GCS_VALIDATEA 2; | GCS_UNICODE 4
    fn commandString(_: *Menu, id: usize, kind: UINT, _: ?*UINT, out: ?[*]u8, max: UINT) callconv(cc) HR {
        if (id >= verbs.len) return E_INVALIDARG;
        const base = kind & 3;
        if (base == 2) return S_OK;
        const t = if (base == 0) verbs[id] else helps[id];
        const o = out orelse return E_INVALIDARG;
        if (max == 0) return E_INVALIDARG;
        const k = @min(t.len, max - 1);
        if (kind & 4 != 0) {
            const ow: [*]align(1) u16 = @ptrCast(o);
            for (t[0..k], 0..) |c, i| ow[i] = c;
            ow[k] = 0;
        } else {
            @memcpy(o[0..k], t[0..k]);
            o[k] = 0;
        }
        return S_OK;
    }
};

const menu_vtbl = MenuVtbl{
    .QueryInterface = menu_impl.query,
    .AddRef = menu_impl.addRef,
    .Release = menu_impl.release,
    .QueryContextMenu = menu_impl.queryMenu,
    .InvokeCommand = menu_impl.invoke,
    .GetCommandString = menu_impl.commandString,
};

// PROPERTIES: what Windows' sheet's General page tells, in a box

fn sizeText(buf: []u8, n: u64) []const u8 {
    var digits: [32]u8 = undefined;
    const d = std.fmt.bufPrint(&digits, "{d}", .{n}) catch return "";
    var grouped: [40]u8 = undefined;
    var g: usize = 0;
    for (d, 0..) |c, i| {
        if (i > 0 and (d.len - i) % 3 == 0) {
            grouped[g] = ',';
            g += 1;
        }
        grouped[g] = c;
        g += 1;
    }
    const units = [_][]const u8{ "KB", "MB", "GB", "TB" };
    if (n < 1024) return std.fmt.bufPrint(buf, "{s} bytes", .{grouped[0..g]}) catch "";
    var v: f64 = @floatFromInt(n);
    var u: usize = 0;
    v /= 1024;
    while (v >= 1024 and u + 1 < units.len) : (u += 1) v /= 1024;
    return std.fmt.bufPrint(buf, "{d:.2} {s} ({s} bytes)", .{ v, units[u], grouped[0..g] }) catch "";
}

fn timeText(buf: []u8, t: abi.Time) []const u8 {
    if (t.year == 0) return "-";
    return std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}", .{ t.year, t.month, t.day, t.hour, t.minute, t.second }) catch "";
}

// ShellExecuteEx's "properties" verb: one item's box
pub fn showProperties(owner: HWND, path: []const u8) void {
    var buf: [600:0]u8 = undefined;
    if (path.len >= buf.len) return;
    @memcpy(buf[0..path.len], path);
    buf[path.len] = 0;
    var m: Menu = .{ .vtbl = undefined, .refs = 0, .n = 1, .hwnd = owner, .paths = @splat(null) };
    m.paths[0] = &buf;
    properties(owner, &m);
}

fn properties(owner: HWND, m: *const Menu) void {
    const u = U() orelse return;
    var text: [1600]u8 = undefined;
    var title: [300]u8 = undefined;
    var t: []const u8 = "";
    var ti: []const u8 = "Properties";
    if (m.n == 1) one: {
        const p = std.mem.span(m.paths[0] orelse break :one);
        const name = baseName(p);
        ti = std.fmt.bufPrint(&title, "{s} Properties", .{name}) catch ti;
        var tb: [64]u8 = undefined;
        if (isRoot(p)) {
            ti = std.fmt.bufPrint(&title, "{c}: Properties", .{std.ascii.toUpper(p[0])}) catch ti;
            t = driveText(&text, p[0]);
            break :one;
        }
        if (folders.virtualName(p) != null) {
            t = std.fmt.bufPrint(&text, "{s}\n\nType:\tSystem folder", .{name}) catch "";
            break :one;
        }
        const st = zdos.stat(p) catch {
            t = std.fmt.bufPrint(&text, "{s}\n\nThe item can't be read.", .{name}) catch "";
            break :one;
        };
        var sb: [80]u8 = undefined;
        var mb: [32]u8 = undefined;
        var cb: [32]u8 = undefined;
        var ab: [64]u8 = undefined;
        t = std.fmt.bufPrint(&text, "{s}\n\nType:\t{s}\nLocation:\t{s}\n{s}{s}{s}Created:\t{s}\nModified:\t{s}\nAttributes:\t{s}", .{
            name,
            files.typeName(p, st.is_dir, &tb),
            parentOf(p),
            if (st.is_dir) "" else "Size:\t",
            if (st.is_dir) "" else sizeText(&sb, st.size),
            if (st.is_dir) "" else "\n",
            timeText(&cb, st.created),
            timeText(&mb, st.modified),
            attrText(&ab, st.attrs),
        }) catch "";
    } else {
        var n_files: u64 = 0;
        var n_dirs: u64 = 0;
        var total: u64 = 0;
        for (m.paths[0..m.n]) |x| {
            const p = std.mem.span(x orelse continue);
            const st = zdos.stat(p) catch {
                n_dirs += 1;
                continue;
            };
            if (st.is_dir) n_dirs += 1 else {
                n_files += 1;
                total += st.size;
            }
        }
        var sb: [80]u8 = undefined;
        const first = std.mem.span(m.paths[0] orelse return);
        t = std.fmt.bufPrint(&text, "{d} files, {d} folders\n\nLocation:\t{s}\nSize of the files:\t{s}", .{ n_files, n_dirs, parentOf(first), sizeText(&sb, total) }) catch "";
    }
    var tw: [1600]u16 = undefined;
    var cw: [300]u16 = undefined;
    const k = w.toWide(t, tw[0 .. tw.len - 1]);
    tw[k] = 0;
    const j = w.toWide(ti, cw[0 .. cw.len - 1]);
    cw[j] = 0;
    const MB_ICONINFORMATION = 0x40;
    _ = u.MessageBoxW(owner, @ptrCast(&tw), @ptrCast(&cw), w.MB_OK | MB_ICONINFORMATION);
}

// A drive's: its label, kind, file system, capacity, used and free
fn driveText(buf: []u8, letter: u8) []const u8 {
    const up = std.ascii.toUpper(letter);
    const info = zdos.driveInfo(up) catch return std.fmt.bufPrint(buf, "{c}:\n\nThe drive can't be read.", .{up}) catch "";
    const label = info.label();
    const kind: []const u8 = if (info.floppy) "Floppy disk" else if (info.removable) "Removable disk" else "Local disk";
    if (!info.ready) return std.fmt.bufPrint(buf, "{s} ({c}:)\n\nType:\t{s}\nState:\tNot ready (no disk)", .{ if (label.len > 0) label else "Drive", up, kind }) catch "";
    const fs = zdos.fileSystemName(info.file_system);
    var cb: [80]u8 = undefined;
    var ub: [80]u8 = undefined;
    var fb: [80]u8 = undefined;
    const pct: u64 = if (info.size > 0) info.free * 100 / info.size else 0;
    return std.fmt.bufPrint(buf, "{s} ({c}:)\n\nType:\t{s}\nFile system:\t{s}\nCapacity:\t{s}\nUsed:\t{s}\nFree:\t{s}, {d} %", .{
        if (label.len > 0) label else "Drive",
        up,
        kind,
        if (fs.len > 0) fs else "Unknown",
        sizeText(&cb, info.size),
        sizeText(&ub, info.size -| info.free),
        sizeText(&fb, info.free),
        pct,
    }) catch "";
}

fn attrText(buf: []u8, at: u8) []const u8 {
    var n: usize = 0;
    const names = [_]struct { bit: u8, name: []const u8 }{
        .{ .bit = abi.Attr.read_only, .name = "Read-only" },
        .{ .bit = abi.Attr.hidden, .name = "Hidden" },
        .{ .bit = abi.Attr.system, .name = "System" },
        .{ .bit = abi.Attr.archive, .name = "Archive" },
    };
    for (names) |x| if (at & x.bit != 0) {
        const sep = if (n > 0) ", " else "";
        const piece = std.fmt.bufPrint(buf[n..], "{s}{s}", .{ sep, x.name }) catch break;
        n += piece.len;
    };
    return if (n == 0) "None" else buf[0..n];
}

// An item's parent folder and its last ID: the item's list holds its
// whole path and works in any folder, so that list is its own last
pub fn SHBindToParent(pidl: P, id: ?*const GUID, out: ?*P, last: ?*P) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    if (!same(id, IID_IShellFolder) and !same(id, IID_IUnknown)) return E_NOINTERFACE;
    var buf: [600]u8 = undefined;
    const p = folders.pathOfPidl(pidl, &buf) orelse return E_INVALIDARG;
    // the desktop holds the drives and Computer:
    const parent = if (isRoot(p) or folders.virtualName(p) != null)
        ""
    else if (std.mem.lastIndexOfScalar(u8, p, '\\')) |i| (if (i <= 2) p[0..3] else p[0..i]) else "";
    o.* = newFolder(parent) orelse return E_OUTOFMEMORY;
    if (last) |l| l.* = pidl;
    return S_OK;
}
