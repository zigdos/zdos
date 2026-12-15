// WINDOWS AS A WHOLE: properties (SetProp), finding and listing them,
// their classes' names and values, their ancestors, points between
// them, redrawing, the desktop window (the screen), registered
// messages, messages to the thread, and what Windows has here as one
// program's windows only (the foreground, other processes').
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../user.zig");
const icons = @import("icons.zig");
const clipboard = @import("clipboard.zig");
const w = zdos.win32;
const cc = w.cc;
const HWND = w.HWND;
const HANDLE = w.HANDLE;
const BOOL = w.BOOL;
const UINT = w.UINT;
const DWORD = w.DWORD;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;
const Wnd = core.Wnd;
const a = core.a;

// PROPERTIES: by atom (below 0x10000) or name, case ignored

fn propName(p: usize, ansi: bool, buf: []u8) []const u8 {
    if (p < 0x10000) return "";
    if (ansi) return std.mem.span(@as([*:0]const u8, @ptrFromInt(p)));
    return w.fromWide(@ptrFromInt(p), -1, buf);
}

fn findProp(x: *Wnd, p: usize, ansi: bool) ?usize {
    var buf: [256]u8 = undefined;
    const name = propName(p, ansi, &buf);
    for (x.props.items, 0..) |pr, i| {
        if (p < 0x10000) {
            if (pr.atom == p) return i;
        } else if (pr.atom == 0 and std.ascii.eqlIgnoreCase(pr.name, name)) return i;
    }
    return null;
}

fn setProp(h: HWND, p: usize, v: HANDLE, ansi: bool) BOOL {
    const x = core.wndOf(h) orelse return 0;
    if (findProp(x, p, ansi)) |i| {
        x.props.items[i].value = v;
        return 1;
    }
    var buf: [256]u8 = undefined;
    const name = a.dupe(u8, propName(p, ansi, &buf)) catch return 0;
    x.props.append(a, .{ .atom = if (p < 0x10000) p else 0, .name = name, .value = v }) catch {
        a.free(name);
        return 0;
    };
    return 1;
}

pub fn SetPropW(h: HWND, p: usize, v: HANDLE) callconv(cc) BOOL {
    return setProp(h, p, v, false);
}

pub fn SetPropA(h: HWND, p: usize, v: HANDLE) callconv(cc) BOOL {
    return setProp(h, p, v, true);
}

pub fn GetPropW(h: HWND, p: usize) callconv(cc) HANDLE {
    const x = core.wndOf(h) orelse return 0;
    return if (findProp(x, p, false)) |i| x.props.items[i].value else 0;
}

pub fn GetPropA(h: HWND, p: usize) callconv(cc) HANDLE {
    const x = core.wndOf(h) orelse return 0;
    return if (findProp(x, p, true)) |i| x.props.items[i].value else 0;
}

fn removeProp(h: HWND, p: usize, ansi: bool) HANDLE {
    const x = core.wndOf(h) orelse return 0;
    const i = findProp(x, p, ansi) orelse return 0;
    const pr = x.props.orderedRemove(i);
    a.free(pr.name);
    return pr.value;
}

pub fn RemovePropW(h: HWND, p: usize) callconv(cc) HANDLE {
    return removeProp(h, p, false);
}

pub fn RemovePropA(h: HWND, p: usize) callconv(cc) HANDLE {
    return removeProp(h, p, true);
}

// LISTING AND FINDING

const WNDENUMPROC = zdos.user_api.WNDENUMPROC;

// The program's top-level windows (the only ones it sees here)
pub fn EnumWindows(proc: ?WNDENUMPROC, lp: LPARAM) callconv(cc) BOOL {
    const p = proc orelse return 0;
    var list: std.ArrayListUnmanaged(HWND) = .empty;
    defer list.deinit(a);
    for (core.slots.items) |s| if (s) |x| if (!x.dead and x.parent == null) {
        list.append(a, x.hwnd) catch return 0;
    };
    for (list.items) |h| if (core.wndOf(h) != null and p(h, lp) == 0) return 1;
    return 1;
}

pub fn EnumThreadWindows(_: DWORD, proc: ?WNDENUMPROC, lp: LPARAM) callconv(cc) BOOL {
    return EnumWindows(proc, lp);
}

fn collect(x: *Wnd, list: *std.ArrayListUnmanaged(HWND)) void {
    for (x.children.items) |c| {
        list.append(a, c.hwnd) catch return;
        collect(c, list);
    }
}

// Every child, each before its own children
pub fn EnumChildWindows(h: HWND, proc: ?WNDENUMPROC, lp: LPARAM) callconv(cc) BOOL {
    const p = proc orelse return 0;
    if (h == 0) return EnumWindows(proc, lp);
    const x = core.wndOf(h) orelse return 0;
    var list: std.ArrayListUnmanaged(HWND) = .empty;
    defer list.deinit(a);
    collect(x, &list);
    for (list.items) |c| if (core.wndOf(c) != null and p(c, lp) == 0) return 1;
    return 1;
}

fn className(x: *const Wnd, buf: []u8) []const u8 {
    const c = core.findClass(x.atom, false) orelse return "";
    const n = @min(c.name_len, buf.len);
    @memcpy(buf[0..n], c.name[0..n]);
    return buf[0..n];
}

// A class (atom or name) and a title, either may be null
fn fits(x: *const Wnd, class_p: usize, title: ?[]const u8, ansi: bool) bool {
    if (class_p != 0) {
        if (class_p < 0x10000) {
            if (x.atom != class_p) return false;
        } else {
            var nb: [256]u8 = undefined;
            var cb: [64]u8 = undefined;
            if (!std.ascii.eqlIgnoreCase(propName(class_p, ansi, &nb), className(x, &cb))) return false;
        }
    }
    if (title) |t| if (!std.mem.eql(u8, t, x.title[0..x.title_len])) return false;
    return true;
}

fn find(parent_h: HWND, after_h: HWND, class_p: usize, title_p: usize, ansi: bool) HWND {
    var tb: [512]u8 = undefined;
    const title: ?[]const u8 = if (title_p == 0) null else propName(title_p, ansi, &tb);
    if (parent_h == 0 or parent_h == core.desktop) {
        var past = after_h == 0;
        for (core.slots.items) |s| if (s) |x| if (!x.dead and x.parent == null) {
            if (!past) {
                past = x.hwnd == after_h;
                continue;
            }
            if (fits(x, class_p, title, ansi)) return x.hwnd;
        };
        return 0;
    }
    const p = core.wndOf(parent_h) orelse return 0;
    var past = after_h == 0;
    for (p.children.items) |c| {
        if (!past) {
            past = c.hwnd == after_h;
            continue;
        }
        if (fits(c, class_p, title, ansi)) return c.hwnd;
    }
    return 0;
}

pub fn FindWindowW(class_p: usize, title: usize) callconv(cc) HWND {
    return find(0, 0, class_p, title, false);
}

pub fn FindWindowA(class_p: usize, title: usize) callconv(cc) HWND {
    return find(0, 0, class_p, title, true);
}

pub fn FindWindowExW(parent: HWND, after: HWND, class_p: usize, title: usize) callconv(cc) HWND {
    return find(parent, after, class_p, title, false);
}

pub fn FindWindowExA(parent: HWND, after: HWND, class_p: usize, title: usize) callconv(cc) HWND {
    return find(parent, after, class_p, title, true);
}

// CLASSES

pub fn GetClassNameW(h: HWND, out: ?[*]u16, max: i32) callconv(cc) i32 {
    const x = core.wndOf(h) orelse return 0;
    const o = out orelse return 0;
    if (max <= 0) return 0;
    var cb: [64]u8 = undefined;
    var wide: [65]u16 = undefined;
    const n = @min(w.toWide(className(x, &cb), &wide), @as(usize, @intCast(max - 1)));
    @memcpy(o[0..n], wide[0..n]);
    o[n] = 0;
    return @intCast(n);
}

pub fn GetClassNameA(h: HWND, out: ?[*]u8, max: i32) callconv(cc) i32 {
    const x = core.wndOf(h) orelse return 0;
    const o = out orelse return 0;
    if (max <= 0) return 0;
    var cb: [64]u8 = undefined;
    const name = className(x, &cb);
    const n = @min(name.len, @as(usize, @intCast(max - 1)));
    @memcpy(o[0..n], name[0..n]);
    o[n] = 0;
    return @intCast(n);
}

const GCL_CBWNDEXTRA = -18;
const GCL_CBCLSEXTRA = -20;
const GCL_STYLE = -26;
const GCLP_WNDPROC = -24;
const GCLP_HBRBACKGROUND = -10;
const GCLP_HCURSOR = -12;
const GCLP_HICON = -14;
const GCLP_HICONSM = -34;
const GCLP_HMODULE = -16;
const GCW_ATOM = -32;

pub fn GetClassLongPtrW(h: HWND, i: i32) callconv(cc) usize {
    const x = core.wndOf(h) orelse return 0;
    const c = core.findClass(x.atom, false) orelse return 0;
    return switch (i) {
        GCL_STYLE => c.style,
        GCLP_WNDPROC => @intFromPtr(c.proc),
        GCLP_HBRBACKGROUND => c.brush,
        GCLP_HCURSOR => 1,
        GCLP_HICON, GCLP_HICONSM => icons.no_picture,
        GCLP_HMODULE => x.instance,
        GCW_ATOM => c.atom,
        GCL_CBWNDEXTRA => @intCast(c.extra),
        else => 0,
    };
}

pub fn GetClassLongW(h: HWND, i: i32) callconv(cc) DWORD {
    return @truncate(GetClassLongPtrW(h, i));
}

pub fn SetClassLongPtrW(h: HWND, i: i32, v: usize) callconv(cc) usize {
    const x = core.wndOf(h) orelse return 0;
    const c = core.findClass(x.atom, false) orelse return 0;
    const old = GetClassLongPtrW(h, i);
    switch (i) {
        GCL_STYLE => c.style = @truncate(v),
        GCLP_HBRBACKGROUND => c.brush = v,
        GCLP_WNDPROC => if (v != 0) {
            c.proc = @ptrFromInt(v);
        },
        else => {},
    }
    return old;
}

pub fn SetClassLongW(h: HWND, i: i32, v: i32) callconv(cc) DWORD {
    return @truncate(SetClassLongPtrW(h, i, @bitCast(@as(isize, v))));
}

// RELATIONS

const GA_PARENT = 1;
const GA_ROOT = 2;
const GA_ROOTOWNER = 3;

pub fn GetAncestor(h: HWND, kind: UINT) callconv(cc) HWND {
    const x = core.wndOf(h) orelse return 0;
    return switch (kind) {
        GA_PARENT => if (x.parent) |p| p.hwnd else core.desktop,
        GA_ROOT => x.top().hwnd,
        GA_ROOTOWNER => blk: {
            var t = x.top();
            while (t.owner) |o| t = o.top();
            break :blk t.hwnd;
        },
        else => 0,
    };
}

pub fn GetDesktopWindow() callconv(cc) HWND {
    return core.desktop;
}

pub fn GetShellWindow() callconv(cc) HWND {
    return 0;
}

// This program's active window, if it has the screen's
pub fn GetForegroundWindow() callconv(cc) HWND {
    return core.GetActiveWindow();
}

pub fn GetTopWindow(h: HWND) callconv(cc) HWND {
    if (h == 0 or h == core.desktop) {
        if (core.active) |x| return x.hwnd;
        return 0;
    }
    const x = core.wndOf(h) orelse return 0;
    const k = x.children.items;
    return if (k.len > 0) k[0].hwnd else 0;
}

pub fn GetLastActivePopup(h: HWND) callconv(cc) HWND {
    return h;
}

pub fn IsWindowUnicode(h: HWND) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    return @intFromBool(!x.ansi);
}

// Minimized: ZWIN's alone knows, and doesn't say (never here)
pub fn IsIconic(h: HWND) callconv(cc) BOOL {
    _ = core.wndOf(h) orelse return 0;
    return 0;
}

// The calling program's: thread 1 of its process
// The thread that made the window, the program's id
pub fn GetWindowThreadProcessId(h: HWND, pid: ?*DWORD) callconv(cc) DWORD {
    const x = core.wndOf(h) orelse return 0;
    if (pid) |p| p.* = core.processId();
    return x.thread;
}

// POINTS BETWEEN WINDOWS (0 or the desktop: the screen)

fn originOf(h: HWND) [2]i32 {
    if (h == 0 or h == core.desktop) return .{ 0, 0 };
    const x = core.wndOf(h) orelse return .{ 0, 0 };
    return core.screenOrigin(x);
}

pub fn MapWindowPoints(from: HWND, to: HWND, pts: ?[*]w.POINT, n: UINT) callconv(cc) i32 {
    const f = originOf(from);
    const t = originOf(to);
    const dx = f[0] - t[0];
    const dy = f[1] - t[1];
    if (pts) |p| for (p[0..n]) |*q| {
        q.x += dx;
        q.y += dy;
    };
    return @bitCast(@as(u32, @as(u16, @bitCast(@as(i16, @truncate(dx))))) | @as(u32, @as(u16, @bitCast(@as(i16, @truncate(dy))))) << 16);
}

// REDRAWING

const RDW_INVALIDATE = 0x0001;
const RDW_ERASE = 0x0004;
const RDW_VALIDATE = 0x0008;
const RDW_UPDATENOW = 0x0100;
const RDW_ERASENOW = 0x0200;
const RDW_FRAME = 0x0400;
const RDW_ALLCHILDREN = 0x0080;
const RDW_NOCHILDREN = 0x0040;

pub fn RedrawWindow(h: HWND, r: ?*const w.RECT, rgn: HANDLE, flags: UINT) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    // a region: its box:
    var box: w.RECT = undefined;
    const area: ?*const w.RECT = if (r) |rr| rr else if (rgn != 0 and core.gdi_t.GetRgnBox(rgn, &box) != 0) &box else null;
    if (flags & RDW_INVALIDATE != 0) {
        const kids: core.Kids = if (flags & RDW_ALLCHILDREN != 0) .all else if (flags & RDW_NOCHILDREN != 0) .none else .auto;
        core.invalidateIn(x, if (area) |p| p.* else x.clientRect(), flags & RDW_ERASE != 0, kids);
    }
    if (flags & RDW_VALIDATE != 0) x.update.clear();
    if (flags & (RDW_UPDATENOW | RDW_ERASENOW) != 0) _ = core.UpdateWindow(h);
    return 1;
}

pub fn InvalidateRgn(h: HWND, rgn: HANDLE, erase: BOOL) callconv(cc) BOOL {
    var box: w.RECT = undefined;
    if (rgn != 0 and core.gdi_t.GetRgnBox(rgn, &box) != 0) return core.InvalidateRect(h, &box, erase);
    return core.InvalidateRect(h, null, erase);
}

pub fn ValidateRgn(h: HWND, _: HANDLE) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    x.update.clear();
    return 1;
}

// The whole window's: the client area's here (USER draws the frames)
pub fn GetWindowDC(h: HWND) callconv(cc) w.HDC {
    return core.GetDC(h);
}

pub fn LockWindowUpdate(_: HWND) callconv(cc) BOOL {
    return 1;
}

pub fn FlashWindow(_: HWND, _: BOOL) callconv(cc) BOOL {
    return 0;
}

pub fn FlashWindowEx(_: ?*const anyopaque) callconv(cc) BOOL {
    return 0;
}

pub fn ShowWindowAsync(h: HWND, cmd: i32) callconv(cc) BOOL {
    return core.ShowWindow(h, cmd);
}

pub fn BringWindowToTop(h: HWND) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    if (x.parent) |p| {
        // first among its parent's children: on top:
        for (p.children.items, 0..) |c, i| if (c == x) {
            _ = p.children.orderedRemove(i);
            p.children.insert(a, 0, x) catch {};
            break;
        };
        core.invalidateTree(x);
        return 1;
    }
    if (x.zw) |*z| core.client.activate(z) catch {};
    return 1;
}

const WINDOWINFO = zdos.user_api.WINDOWINFO;

pub fn GetWindowInfo(h: HWND, out: ?*WINDOWINFO) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    const o = out orelse return 0;
    var wr: w.RECT = undefined;
    _ = core.GetWindowRect(h, &wr);
    const org = core.screenOrigin(x);
    const cr = x.clientRect().offset(org[0], org[1]);
    o.* = .{
        .cbSize = @sizeOf(WINDOWINFO),
        .rcWindow = wr,
        .rcClient = cr,
        .dwStyle = x.style,
        .dwExStyle = x.ex,
        .dwWindowStatus = @intFromBool(core.active == x),
        .cxWindowBorders = @intCast(@max(0, cr.left - wr.left)),
        .cyWindowBorders = @intCast(@max(0, wr.bottom - cr.bottom)),
        .atomWindowType = x.atom,
        .wCreatorVersion = 0x0500,
    };
    return 1;
}

// MESSAGES

// One program, one thread of windows: no waiting for another
pub fn SendMessageTimeoutW(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM, _: UINT, _: UINT, result: ?*usize) callconv(cc) LRESULT {
    const r = core.SendMessageW(h, msg, wp, lp);
    if (result) |p| p.* = @bitCast(r);
    return 1;
}

pub fn SendMessageTimeoutA(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM, flags: UINT, ms: UINT, result: ?*usize) callconv(cc) LRESULT {
    return SendMessageTimeoutW(h, msg, wp, lp, flags, ms, result);
}

pub fn SendNotifyMessageW(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) BOOL {
    _ = core.SendMessageW(h, msg, wp, lp);
    return 1;
}

// To the program's own queue (its windows' thread)
pub fn PostThreadMessageW(_: DWORD, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) BOOL {
    core.post(0, msg, wp, lp);
    return 1;
}

pub fn PostThreadMessageA(tid: DWORD, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) BOOL {
    return PostThreadMessageW(tid, msg, wp, lp);
}

// Windows shares one table of names with clipboard formats
pub fn RegisterWindowMessageW(name: ?[*:0]const u16) callconv(cc) UINT {
    return clipboard.RegisterClipboardFormatW(name);
}

pub fn RegisterWindowMessageA(name: ?[*:0]const u8) callconv(cc) UINT {
    return clipboard.RegisterClipboardFormatA(name);
}

pub fn AllowSetForegroundWindow(_: DWORD) callconv(cc) BOOL {
    return 1;
}

// The A forms: a class is the same for both
pub fn GetClassLongA(h: HWND, i: i32) callconv(cc) DWORD {
    return GetClassLongW(h, i);
}

pub fn SetClassLongA(h: HWND, i: i32, v: i32) callconv(cc) DWORD {
    return SetClassLongW(h, i, v);
}
