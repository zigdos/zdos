// OLDER USER32 CALLS that ZDOS has no use for, answered as Windows
// does without the feature: display configuration queries (not
// supported), shutting down (not the program's), and A forms. DDE
// and WinHelp are LEGACY.ZDL's.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../user.zig");
const chars = @import("chars.zig");
const input = @import("input.zig");
const drawing = @import("drawing.zig");
const w = zdos.win32;
const cc = w.cc;
const HDC = w.HDC;
const HWND = w.HWND;
const HANDLE = w.HANDLE;
const BOOL = w.BOOL;
const UINT = w.UINT;
const DWORD = w.DWORD;
const LPARAM = w.LPARAM;
const RECT = w.RECT;
const a = zdos.allocator;

pub fn CharNextA(p: ?[*:0]const u8) callconv(cc) ?[*:0]const u8 {
    return chars.CharNextExA(0, p, 0);
}

pub fn SetMessageQueue(_: i32) callconv(cc) BOOL {
    return 1;
}

// SM_CXMENUCHECK, SM_CYMENUCHECK as one LONG
pub fn GetMenuCheckMarkDimensions() callconv(cc) i32 {
    const cx: u32 = @intCast(core.GetSystemMetrics(71) & 0xFFFF);
    const cy: u32 = @intCast(core.GetSystemMetrics(72) & 0xFFFF);
    return @bitCast(cx | cy << 16);
}

const DSTINVERT: u32 = 0x00550009;

pub fn InvertRect(dc: HDC, r: ?*const RECT) callconv(cc) BOOL {
    const p = r orelse return 0;
    const g = core.gdiTable() orelse return 0;
    return g.PatBlt(dc, p.left, p.top, p.right - p.left, p.bottom - p.top, DSTINVERT);
}

// The window's update region isn't a DC's clip here: nothing to
// take out (NULLREGION)
pub fn ExcludeUpdateRgn(_: HDC, _: HWND) callconv(cc) i32 {
    return 1;
}

// Logging off or shutting down is ZDOS's, not a program's
pub fn ExitWindowsEx(_: UINT, _: DWORD) callconv(cc) BOOL {
    return 0;
}

pub fn CharPrevA(start: ?[*:0]const u8, p: ?[*:0]const u8) callconv(cc) ?[*:0]const u8 {
    return chars.CharPrevExA(0, start, p, 0);
}

// A menu item's place on the screen: menus here aren't laid out
// for programs to ask
pub fn GetMenuItemRect(_: HWND, _: HANDLE, _: UINT, _: ?*RECT) callconv(cc) BOOL {
    return 0;
}

// Locking the screen is ZDOS's
pub fn LockWorkStation() callconv(cc) BOOL {
    return 0;
}

// Shutting down isn't blocked by programs: the reason is noted, not kept
pub fn ShutdownBlockReasonCreate(_: HWND, _: ?[*:0]const u16) callconv(cc) BOOL {
    return 1;
}

pub fn ShutdownBlockReasonDestroy(_: HWND) callconv(cc) BOOL {
    return 1;
}

pub fn ImmSetCompositionFontA(h: HANDLE, f: ?*const anyopaque) callconv(cc) BOOL {
    return input.ImmSetCompositionFontW(h, f);
}

// A text made wide (UTF-8, ZDOS's code page): n < 0 up to its NUL
fn wide(s: [*]const u8, n: i32, buf: []u16) usize {
    const len: usize = if (n < 0) std.mem.len(@as([*:0]const u8, @ptrCast(s))) else @intCast(n);
    return w.toWide(s[0..len], buf);
}

pub fn TabbedTextOutA(dc: HDC, x: i32, y: i32, s: ?[*]const u8, n: i32, nstops: i32, stops: ?[*]const i32, origin: i32) callconv(cc) i32 {
    var buf: [1024]u16 = undefined;
    const k = wide(s orelse return 0, n, &buf);
    return drawing.TabbedTextOutW(dc, x, y, &buf, @intCast(k), nstops, stops, origin);
}

pub fn GetTabbedTextExtentA(dc: HDC, s: ?[*]const u8, n: i32, nstops: i32, stops: ?[*]const i32) callconv(cc) DWORD {
    var buf: [1024]u16 = undefined;
    const k = wide(s orelse return 0, n, &buf);
    return drawing.GetTabbedTextExtentW(dc, &buf, @intCast(k), nstops, stops);
}

// DEVMODEA: DEVMODEW with 32-byte names (156 bytes, the names
// at 0 and 70; W: 220, at 0 and 102)
const devmode_a = 156;
const devmode_w = 220;

fn modeToA(src: *const [devmode_w]u8, dst: [*]u8) void {
    @memset(dst[0..devmode_a], 0);
    narrowName(src[0..64], dst[0..32]);
    @memcpy(dst[32..70], src[64..102]);
    narrowName(src[102..166], dst[70..102]);
    @memcpy(dst[102..156], src[166..220]);
    std.mem.writeInt(u16, dst[36..38], devmode_a, .little); // dmSize
}

fn modeToW(src: [*]const u8, dst: *[devmode_w]u8) void {
    @memset(dst, 0);
    wideName(src[0..32], dst[0..64]);
    @memcpy(dst[64..102], src[32..70]);
    wideName(src[70..102], dst[102..166]);
    @memcpy(dst[166..220], src[102..156]);
    std.mem.writeInt(u16, dst[68..70], devmode_w, .little);
}

fn narrowName(src: []const u8, dst: []u8) void {
    for (dst, 0..) |*c, i| {
        const v = std.mem.readInt(u16, src[i * 2 ..][0..2], .little);
        c.* = if (v < 0x80) @intCast(v) else '?';
    }
    dst[dst.len - 1] = 0;
}

fn wideName(src: []const u8, dst: []u8) void {
    for (src, 0..) |c, i| std.mem.writeInt(u16, dst[i * 2 ..][0..2], c, .little);
}

pub fn EnumDisplaySettingsA(_: ?[*:0]const u8, mode: DWORD, out: ?*anyopaque) callconv(cc) BOOL {
    const o: [*]u8 = @ptrCast(out orelse return 0);
    var mw: [devmode_w]u8 = undefined;
    if (input.EnumDisplaySettingsW(null, mode, &mw) == 0) return 0;
    modeToA(&mw, o);
    return 1;
}

pub fn ChangeDisplaySettingsA(mode: ?*const anyopaque, flags: DWORD) callconv(cc) i32 {
    const p: [*]const u8 = @ptrCast(mode orelse return input.ChangeDisplaySettingsW(null, flags));
    var mw: [devmode_w]u8 = undefined;
    modeToW(p, &mw);
    return input.ChangeDisplaySettingsW(&mw, flags);
}

pub fn ChangeDisplaySettingsExA(_: ?[*:0]const u8, mode: ?*const anyopaque, _: HWND, flags: DWORD, _: ?*anyopaque) callconv(cc) i32 {
    return ChangeDisplaySettingsA(mode, flags);
}

// The callback's way isn't taken (as GrayStringW): lp is the text
pub fn GrayStringA(dc: HDC, br: HANDLE, f: ?*const anyopaque, lp: isize, n: i32, x: i32, y: i32, cx: i32, cy: i32) callconv(cc) BOOL {
    if (lp == 0) return 0;
    var buf: [1024]u16 = undefined;
    const k = wide(@ptrFromInt(@as(usize, @bitCast(lp))), if (n > 0) n else -1, &buf);
    return drawing.GrayStringW(dc, br, f, @bitCast(@intFromPtr(&buf)), @intCast(k), x, y, cx, cy);
}

const DISPLAY_DEVICEA = zdos.user_api.DISPLAY_DEVICEA;

pub fn EnumDisplayDevicesA(dev: ?[*:0]const u8, i: DWORD, out: ?*DISPLAY_DEVICEA, flags: DWORD) callconv(cc) BOOL {
    const o = out orelse return 0;
    _ = dev;
    var wd: zdos.user_api.DISPLAY_DEVICEW = undefined;
    wd.cb = @sizeOf(zdos.user_api.DISPLAY_DEVICEW);
    if (input.EnumDisplayDevicesW(null, i, &wd, flags) == 0) return 0;
    const cb = o.cb;
    o.* = std.mem.zeroes(DISPLAY_DEVICEA);
    o.cb = cb;
    narrow(&wd.DeviceName, &o.DeviceName);
    narrow(&wd.DeviceString, &o.DeviceString);
    narrow(&wd.DeviceID, &o.DeviceID);
    narrow(&wd.DeviceKey, &o.DeviceKey);
    o.StateFlags = wd.StateFlags;
    return 1;
}

fn narrow(src: []const u16, dst: []u8) void {
    const n = std.mem.indexOfScalar(u16, src, 0) orelse src.len;
    const t = w.fromWide(src.ptr, @intCast(n), dst[0 .. dst.len - 1]);
    dst[t.len] = 0;
}

// DISPLAY CONFIGURATION (Windows 7's): not supported, so programs
// keep to EnumDisplaySettings

const ERROR_NOT_SUPPORTED = 50;

pub fn GetDisplayConfigBufferSizes(_: u32, paths: ?*u32, modes: ?*u32) callconv(cc) i32 {
    if (paths) |p| p.* = 0;
    if (modes) |m| m.* = 0;
    return ERROR_NOT_SUPPORTED;
}

pub fn QueryDisplayConfig(_: u32, _: ?*u32, _: ?*anyopaque, _: ?*u32, _: ?*anyopaque, _: ?*anyopaque) callconv(cc) i32 {
    return ERROR_NOT_SUPPORTED;
}

pub fn DisplayConfigGetDeviceInfo(_: ?*anyopaque) callconv(cc) i32 {
    return ERROR_NOT_SUPPORTED;
}

// MDI's system keys: Ctrl+F4 closes the active child, Ctrl+F6 (and
// Ctrl+Tab) moves to the next
pub fn TranslateMDISysAccel(client: HWND, msg: ?*const w.MSG) callconv(cc) BOOL {
    const m = msg orelse return 0;
    if (m.message != 0x100 and m.message != 0x104) return 0; // WM_KEYDOWN, WM_SYSKEYDOWN
    if (core.GetKeyState(0x11) >= 0) return 0; // VK_CONTROL up
    const active: HWND = @bitCast(core.SendMessageW(client, 0x229, 0, 0)); // WM_MDIGETACTIVE
    if (active == 0) return 0;
    switch (m.wParam) {
        0x73 => _ = core.PostMessageW(active, 0x112, 0xF060, 0), // VK_F4: WM_SYSCOMMAND SC_CLOSE
        0x75, 0x09 => _ = core.SendMessageW(client, 0x224, active, 0), // VK_F6, VK_TAB: WM_MDINEXT
        else => return 0,
    }
    return 1;
}

// WINDOWS AS ICONS, STATIONS AND DESKTOPS

// Minimizes it; it isn't destroyed (Windows' CloseWindow)
pub fn CloseWindow(h: HWND) callconv(cc) BOOL {
    if (core.wndOf(h) == null) return 0;
    _ = core.ShowWindow(h, 6); // SW_MINIMIZE
    return 1;
}

pub fn OpenIcon(h: HWND) callconv(cc) BOOL {
    if (core.wndOf(h) == null) return 0;
    _ = core.ShowWindow(h, 9); // SW_RESTORE
    return 1;
}

// One window station and desktop, the user's: WinSta0\Default
const window_station: HANDLE = 0x5753; // "WS"
const desktop: HANDLE = 0x4454; // "DT"

pub fn GetProcessWindowStation() callconv(cc) HANDLE {
    return window_station;
}

pub fn GetThreadDesktop(_: DWORD) callconv(cc) HANDLE {
    return desktop;
}

// Only those two open; no others made
fn named(name: ?[*:0]const u16, want: []const u8) bool {
    var buf: [64]u8 = undefined;
    const n = w.fromWide(name orelse return false, -1, &buf);
    return std.ascii.eqlIgnoreCase(n, want);
}

fn namedA(name: ?[*:0]const u8, want: []const u8) bool {
    return std.ascii.eqlIgnoreCase(std.mem.span(name orelse return false), want);
}

pub fn OpenInputDesktop(_: DWORD, _: BOOL, _: DWORD) callconv(cc) HANDLE {
    return desktop;
}

pub fn OpenDesktopW(name: ?[*:0]const u16, _: DWORD, _: BOOL, _: DWORD) callconv(cc) HANDLE {
    return if (named(name, "Default")) desktop else 0;
}

pub fn OpenDesktopA(name: ?[*:0]const u8, _: DWORD, _: BOOL, _: DWORD) callconv(cc) HANDLE {
    return if (namedA(name, "Default")) desktop else 0;
}

// "Default" opened; a new one refused (ERROR_ACCESS_DENIED's answer)
pub fn CreateDesktopW(name: ?[*:0]const u16, _: ?*const anyopaque, _: ?*const anyopaque, _: DWORD, _: DWORD, _: ?*const anyopaque) callconv(cc) HANDLE {
    return if (named(name, "Default")) desktop else 0;
}

pub fn CreateDesktopA(name: ?[*:0]const u8, _: ?*const anyopaque, _: ?*const anyopaque, _: DWORD, _: DWORD, _: ?*const anyopaque) callconv(cc) HANDLE {
    return if (namedA(name, "Default")) desktop else 0;
}

pub fn CloseDesktop(h: HANDLE) callconv(cc) BOOL {
    return @intFromBool(h == desktop);
}

pub fn SetThreadDesktop(h: HANDLE) callconv(cc) BOOL {
    return @intFromBool(h == desktop);
}

// The program's top-level windows
pub fn EnumDesktopWindows(h: HANDLE, proc: ?*const fn (HWND, isize) callconv(cc) BOOL, lp: isize) callconv(cc) BOOL {
    if (h != 0 and h != desktop) return 0;
    const f = proc orelse return 0;
    var list: std.ArrayListUnmanaged(HWND) = .empty;
    defer list.deinit(core.a);
    for (core.slots.items) |s| {
        const x = s orelse continue;
        if (!x.dead and x.parent == null) list.append(core.a, x.hwnd) catch return 0;
    }
    for (list.items) |x| if (f(x, lp) == 0) break;
    return 1;
}

pub fn CreateWindowStationW(_: ?[*:0]const u16, _: DWORD, _: DWORD, _: ?*const anyopaque) callconv(cc) HANDLE {
    return 0;
}

pub fn CreateWindowStationA(_: ?[*:0]const u8, _: DWORD, _: DWORD, _: ?*const anyopaque) callconv(cc) HANDLE {
    return 0;
}

pub fn OpenWindowStationW(name: ?[*:0]const u16, _: BOOL, _: DWORD) callconv(cc) HANDLE {
    return if (named(name, "WinSta0")) window_station else 0;
}

pub fn OpenWindowStationA(name: ?[*:0]const u8, _: BOOL, _: DWORD) callconv(cc) HANDLE {
    return if (namedA(name, "WinSta0")) window_station else 0;
}

pub fn CloseWindowStation(h: HANDLE) callconv(cc) BOOL {
    return @intFromBool(h == window_station);
}

pub fn SetProcessWindowStation(h: HANDLE) callconv(cc) BOOL {
    return @intFromBool(h == window_station);
}

// No security descriptors kept
pub fn GetUserObjectSecurity(_: HANDLE, _: ?*const DWORD, _: ?*anyopaque, _: DWORD, need: ?*DWORD) callconv(cc) BOOL {
    if (need) |n| n.* = 0;
    return 0;
}

const UOI_FLAGS = 1;
const UOI_NAME = 2;
const UOI_TYPE = 3;
const UOI_USER_SID = 4;
const UOI_HEAPSIZE = 5;
const UOI_IO = 6;

// The answer's bytes; null: not a station or desktop, or no such item
fn objectInfo(h: HANDLE, index: i32, buf: *[32]u8) ?[]const u8 {
    if (h != window_station and h != desktop) return null;
    const station = h == window_station;
    return switch (index) {
        // USEROBJECTFLAGS: inherit, reserved, WSF_VISIBLE:
        UOI_FLAGS => blk: {
            std.mem.writeInt(u32, buf[0..4], 0, .little);
            std.mem.writeInt(u32, buf[4..8], 0, .little);
            std.mem.writeInt(u32, buf[8..12], 1, .little);
            break :blk buf[0..12];
        },
        UOI_NAME => if (station) "WinSta0" else "Default",
        UOI_TYPE => if (station) "WindowStation" else "Desktop",
        UOI_USER_SID => "",
        UOI_HEAPSIZE => blk: {
            std.mem.writeInt(u32, buf[0..4], 20480, .little); // KB
            break :blk buf[0..4];
        },
        UOI_IO => blk: {
            std.mem.writeInt(u32, buf[0..4], 1, .little);
            break :blk buf[0..4];
        },
        else => null,
    };
}

fn userObject(h: HANDLE, index: i32, out: ?*anyopaque, len: DWORD, need: ?*DWORD, utf16: bool) BOOL {
    var b: [32]u8 = undefined;
    const v = objectInfo(h, index, &b) orelse return 0;
    const text = index == UOI_NAME or index == UOI_TYPE;
    // text with its NUL, in the form's units; none for the SID:
    const size: DWORD = if (!text) @intCast(v.len) else @intCast((v.len + 1) * @as(usize, if (utf16) 2 else 1));
    if (need) |n| n.* = size;
    if (len < size) return 0;
    const o: [*]u8 = @ptrCast(out orelse return @intFromBool(size == 0));
    if (!text) {
        @memcpy(o[0..v.len], v);
    } else if (utf16) {
        for (v, 0..) |c, i| std.mem.writeInt(u16, o[2 * i ..][0..2], c, .little);
        std.mem.writeInt(u16, o[2 * v.len ..][0..2], 0, .little);
    } else {
        @memcpy(o[0..v.len], v);
        o[v.len] = 0;
    }
    return 1;
}

pub fn GetUserObjectInformationW(h: HANDLE, index: i32, out: ?*anyopaque, len: DWORD, need: ?*DWORD) callconv(cc) BOOL {
    return userObject(h, index, out, len, need, true);
}

pub fn GetUserObjectInformationA(h: HANDLE, index: i32, out: ?*anyopaque, len: DWORD, need: ?*DWORD) callconv(cc) BOOL {
    return userObject(h, index, out, len, need, false);
}
