// The program's resources as USER32 reads them (found through
// FindResource in KERNEL.ZDL): string tables, menus (MENU and MENUEX
// templates), dialogs by name, accelerator tables and their keys.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../user.zig");
const menus = @import("menus.zig");
const dialogs = @import("dialogs.zig");
const w = zdos.win32;
const cc = w.cc;
const HANDLE = w.HANDLE;
const HWND = w.HWND;
const BOOL = w.BOOL;
const UINT = w.UINT;
const LPARAM = w.LPARAM;
const a = core.a;

const RT_MENU = 4;
const RT_DIALOG = 5;
const RT_STRING = 6;
const RT_ACCELERATOR = 9;

var kernel: ?*const zdos.kernel_api.Api = null;

fn K() ?*const zdos.kernel_api.Api {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return null;
    return kernel;
}

// A resource's data (MAKEINTRESOURCE or a name, W or A)
fn data(inst: HANDLE, name: usize, kind: u16, wide: bool) ?[]const u8 {
    const k = K() orelse return null;
    const r = if (wide)
        k.FindResourceW(inst, @ptrFromInt(name), @ptrFromInt(kind))
    else
        k.FindResourceA(inst, @ptrFromInt(name), @ptrFromInt(kind));
    if (r == 0) return null;
    const h = k.LoadResource(inst, r);
    const p: [*]const u8 = @ptrCast(k.LockResource(h) orelse return null);
    return p[0..k.SizeofResource(inst, r)];
}

// STRINGS: blocks of 16 (block id / 16 + 1), each a length and its units

fn string(inst: HANDLE, id: UINT) ?[]const u16 {
    const block = data(inst, (id >> 4) + 1, RT_STRING, true) orelse return null;
    var at: usize = 0;
    var i: UINT = 0;
    while (at + 2 <= block.len) : (i += 1) {
        const n = std.mem.readInt(u16, block[at..][0..2], .little);
        at += 2;
        if (i == (id & 15)) {
            if (n == 0 or at + n * 2 > block.len) return null;
            const p: [*]const u16 = @ptrCast(@alignCast(block.ptr + at));
            return p[0..n];
        }
        at += n * 2;
    }
    return null;
}

// max 0: buf gets a pointer to the text itself (read-only), as Windows
pub fn LoadStringW(inst: HANDLE, id: UINT, buf: ?[*]u16, max: i32) callconv(cc) i32 {
    const s = string(inst, id) orelse {
        if (buf != null and max > 0) buf.?[0] = 0;
        return 0;
    };
    const out = buf orelse return 0;
    if (max == 0) {
        @as(*align(1) usize, @ptrCast(out)).* = @intFromPtr(s.ptr);
        return @intCast(s.len);
    }
    const n = @min(s.len, @as(usize, @intCast(max)) - 1);
    @memcpy(out[0..n], s[0..n]);
    out[n] = 0;
    return @intCast(n);
}

pub fn LoadStringA(inst: HANDLE, id: UINT, buf: ?[*]u8, max: i32) callconv(cc) i32 {
    const out = buf orelse return 0;
    if (max <= 0) return 0;
    const s = string(inst, id) orelse {
        out[0] = 0;
        return 0;
    };
    var tmp: [4096]u8 = undefined;
    const t = w.fromWide(s.ptr, @intCast(s.len), &tmp);
    const n = @min(t.len, @as(usize, @intCast(max)) - 1);
    @memcpy(out[0..n], t[0..n]);
    out[n] = 0;
    return @intCast(n);
}

// MENUS

const MF_POPUP = 0x10;
const MF_END = 0x80;

const Reader = struct {
    d: []const u8,
    at: usize = 0,

    fn word(r: *Reader) ?u16 {
        if (r.at + 2 > r.d.len) return null;
        const v = std.mem.readInt(u16, r.d[r.at..][0..2], .little);
        r.at += 2;
        return v;
    }

    fn dword(r: *Reader) ?u32 {
        if (r.at + 4 > r.d.len) return null;
        const v = std.mem.readInt(u32, r.d[r.at..][0..4], .little);
        r.at += 4;
        return v;
    }

    // A 0-ended UTF-16 string where it is (aligned as .res data is)
    fn text(r: *Reader) ?[*:0]const u16 {
        const start = r.at;
        while (true) {
            const c = r.word() orelse return null;
            if (c == 0) break;
        }
        return @ptrCast(@alignCast(r.d.ptr + start));
    }

    fn align4(r: *Reader) void {
        r.at = std.mem.alignForward(usize, r.at, 4);
    }
};

// MENU's items: flags, an id unless a popup, the text; MF_END ends a level
fn readItems(r: *Reader, menu: HANDLE) bool {
    while (true) {
        const flags = r.word() orelse return false;
        const popup = flags & MF_POPUP != 0;
        const id: u16 = if (popup) 0 else r.word() orelse return false;
        const t = r.text() orelse return false;
        const item_flags: UINT = flags & ~@as(UINT, MF_END);
        if (popup) {
            const sub = menus.CreatePopupMenu();
            if (!readItems(r, sub)) return false;
            _ = menus.AppendMenuW(menu, item_flags, sub, t);
        } else if (id == 0 and t[0] == 0 and flags & ~@as(UINT, MF_END) == 0) {
            _ = menus.AppendMenuW(menu, 0x800, 0, null); // MF_SEPARATOR
        } else {
            _ = menus.AppendMenuW(menu, item_flags, id, t);
        }
        if (flags & MF_END != 0) return true;
    }
}

// MENUEX's items: type, state, id, flags (1: a popup, 0x80: the last),
// the text, aligned; a popup's help id, then its items
fn readItemsEx(r: *Reader, menu: HANDLE) bool {
    while (true) {
        r.align4();
        const kind = r.dword() orelse return false;
        const state = r.dword() orelse return false;
        const id = r.dword() orelse return false;
        const flags = r.word() orelse return false;
        const t = r.text() orelse return false;
        const item_flags: UINT = (kind & 0x800) | (state & 0x0B) | (kind & 0x4060); // separator, checked/grayed, breaks, right
        if (flags & 1 != 0) {
            r.align4();
            _ = r.dword() orelse return false;
            const sub = menus.CreatePopupMenu();
            if (!readItemsEx(r, sub)) return false;
            _ = menus.AppendMenuW(menu, item_flags | MF_POPUP, sub, t);
        } else if (kind & 0x800 != 0) {
            _ = menus.AppendMenuW(menu, 0x800, 0, null);
        } else {
            _ = menus.AppendMenuW(menu, item_flags, id, t);
        }
        if (flags & 0x80 != 0) return true;
    }
}

pub fn LoadMenuIndirectW(tpl: ?*const anyopaque) callconv(cc) HANDLE {
    const p: [*]const u8 = @ptrCast(tpl orelse return 0);
    // the length isn't given: read as far as the items go:
    var r: Reader = .{ .d = p[0 .. 1 << 20] };
    const version = r.word() orelse return 0;
    const offset = r.word() orelse return 0;
    const menu = menus.CreateMenu();
    if (version == 1) {
        r.at = 4 + offset;
        if (!readItemsEx(&r, menu)) {
            _ = menus.DestroyMenu(menu);
            return 0;
        }
        return menu;
    }
    r.at += offset;
    if (!readItems(&r, menu)) {
        _ = menus.DestroyMenu(menu);
        return 0;
    }
    return menu;
}

pub fn LoadMenuW(inst: HANDLE, name: ?[*:0]const u16) callconv(cc) HANDLE {
    const d = data(inst, @intFromPtr(name), RT_MENU, true) orelse return 0;
    return LoadMenuIndirectW(d.ptr);
}

pub fn LoadMenuA(inst: HANDLE, name: ?[*:0]const u8) callconv(cc) HANDLE {
    const d = data(inst, @intFromPtr(name), RT_MENU, false) orelse return 0;
    return LoadMenuIndirectW(d.ptr);
}

// DIALOGS BY NAME: their templates to the Indirect functions

pub fn DialogBoxParamW(inst: HANDLE, name: ?[*:0]const u16, owner: HWND, proc: ?w.DLGPROC, param: LPARAM) callconv(cc) isize {
    const d = data(inst, @intFromPtr(name), RT_DIALOG, true) orelse return -1;
    return dialogs.DialogBoxIndirectParamW(inst, d.ptr, owner, proc, param);
}

pub fn DialogBoxParamA(inst: HANDLE, name: ?[*:0]const u8, owner: HWND, proc: ?w.DLGPROC, param: LPARAM) callconv(cc) isize {
    const d = data(inst, @intFromPtr(name), RT_DIALOG, false) orelse return -1;
    return dialogs.DialogBoxIndirectParamA(inst, d.ptr, owner, proc, param);
}

pub fn CreateDialogParamW(inst: HANDLE, name: ?[*:0]const u16, owner: HWND, proc: ?w.DLGPROC, param: LPARAM) callconv(cc) HWND {
    const d = data(inst, @intFromPtr(name), RT_DIALOG, true) orelse return 0;
    return dialogs.CreateDialogIndirectParamW(inst, d.ptr, owner, proc, param);
}

pub fn CreateDialogParamA(inst: HANDLE, name: ?[*:0]const u8, owner: HWND, proc: ?w.DLGPROC, param: LPARAM) callconv(cc) HWND {
    const d = data(inst, @intFromPtr(name), RT_DIALOG, false) orelse return 0;
    return dialogs.CreateDialogIndirectParamA(inst, d.ptr, owner, proc, param);
}

// ACCELERATORS: tables of ACCEL (fVirt, key, cmd) by a handle

pub const ACCEL = w.ACCEL;

const FVIRTKEY = 0x01;
const FSHIFT = 0x04;
const FCONTROL = 0x08;
const FALT = 0x10;

var tables: std.ArrayListUnmanaged(?[]ACCEL) = .empty;

fn newTable(list: []ACCEL) HANDLE {
    for (tables.items, 0..) |t, i| if (t == null) {
        tables.items[i] = list;
        return 0xACC0000 + i;
    };
    tables.append(a, list) catch {
        a.free(list);
        return 0;
    };
    return 0xACC0000 + tables.items.len - 1;
}

fn tableOf(h: HANDLE) ?[]ACCEL {
    if (h < 0xACC0000) return null;
    const i = h - 0xACC0000;
    if (i >= tables.items.len) return null;
    return tables.items[i];
}

// RT_ACCELERATOR: 8-byte entries (flags, key, id, pad); 0x80: the last
fn loadAccel(d: []const u8) HANDLE {
    var list: std.ArrayListUnmanaged(ACCEL) = .empty;
    var at: usize = 0;
    while (at + 8 <= d.len) : (at += 8) {
        const flags = std.mem.readInt(u16, d[at..][0..2], .little);
        list.append(a, .{
            .fVirt = @truncate(flags & 0x7F),
            .key = std.mem.readInt(u16, d[at + 2 ..][0..2], .little),
            .cmd = std.mem.readInt(u16, d[at + 4 ..][0..2], .little),
        }) catch break;
        if (flags & 0x80 != 0) break;
    }
    return newTable(list.toOwnedSlice(a) catch return 0);
}

pub fn LoadAcceleratorsW(inst: HANDLE, name: ?[*:0]const u16) callconv(cc) HANDLE {
    return loadAccel(data(inst, @intFromPtr(name), RT_ACCELERATOR, true) orelse return 0);
}

pub fn LoadAcceleratorsA(inst: HANDLE, name: ?[*:0]const u8) callconv(cc) HANDLE {
    return loadAccel(data(inst, @intFromPtr(name), RT_ACCELERATOR, false) orelse return 0);
}

pub fn CreateAcceleratorTableW(list: ?[*]const ACCEL, n: i32) callconv(cc) HANDLE {
    if (n <= 0) return 0;
    const copy = a.dupe(ACCEL, list.?[0..@intCast(n)]) catch return 0;
    return newTable(copy);
}

pub fn DestroyAcceleratorTable(h: HANDLE) callconv(cc) BOOL {
    const t = tableOf(h) orelse return 0;
    a.free(t);
    tables.items[h - 0xACC0000] = null;
    return 1;
}

pub fn CopyAcceleratorTableW(h: HANDLE, out: ?[*]ACCEL, n: i32) callconv(cc) i32 {
    const t = tableOf(h) orelse return 0;
    const o = out orelse return @intCast(t.len);
    const k = @min(t.len, @as(usize, @intCast(@max(n, 0))));
    @memcpy(o[0..k], t[0..k]);
    return @intCast(k);
}

// A key message matching an entry: WM_COMMAND (HIWORD 1) to hwnd
pub fn TranslateAcceleratorW(hwnd: HWND, h: HANDLE, msg: ?*const w.MSG) callconv(cc) i32 {
    const t = tableOf(h) orelse return 0;
    const m = msg orelse return 0;
    const key_msg = m.message == w.WM_KEYDOWN or m.message == w.WM_SYSKEYDOWN;
    const char_msg = m.message == w.WM_CHAR or m.message == w.WM_SYSCHAR;
    if (!key_msg and !char_msg) return 0;
    const shift = core.GetKeyState(0x10) < 0;
    const ctrl = core.GetKeyState(0x11) < 0;
    const alt = core.GetKeyState(0x12) < 0;
    for (t) |e| {
        const virt = e.fVirt & FVIRTKEY != 0;
        if (virt != key_msg) continue;
        if (virt) {
            if (m.wParam != e.key) continue;
            if ((e.fVirt & FSHIFT != 0) != shift or (e.fVirt & FCONTROL != 0) != ctrl or (e.fVirt & FALT != 0) != alt) continue;
        } else {
            if (m.wParam != e.key) continue;
            if (e.fVirt & FALT != 0 and !alt) continue;
        }
        _ = core.send(core.wndOf(hwnd) orelse return 0, w.WM_COMMAND, @as(usize, e.cmd) | (1 << 16), 0);
        return 1;
    }
    return 0;
}

pub fn TranslateAcceleratorA(hwnd: HWND, h: HANDLE, msg: ?*const w.MSG) callconv(cc) i32 {
    return TranslateAcceleratorW(hwnd, h, msg);
}

// The A forms: an entry's key is a virtual key or a character, the
// same for ASCII
pub fn CreateAcceleratorTableA(list: ?[*]const ACCEL, n: i32) callconv(cc) HANDLE {
    return CreateAcceleratorTableW(list, n);
}

pub fn CopyAcceleratorTableA(h: HANDLE, out: ?[*]ACCEL, n: i32) callconv(cc) i32 {
    return CopyAcceleratorTableW(h, out, n);
}
