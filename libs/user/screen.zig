// The screen as USER32 tells it: one monitor (its work area ZWIN's),
// the pointer and the window under it, a window's placement (normal,
// maximized), classes' records, keys' scan codes, bitmaps and images
// from the program's resources.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../user.zig");
const icons = @import("icons.zig");
const w = zdos.win32;
const cc = w.cc;
const HANDLE = w.HANDLE;
const HWND = w.HWND;
const BOOL = w.BOOL;
const UINT = w.UINT;
const DWORD = w.DWORD;
const Rect = core.Rect;
const Wnd = core.Wnd;

// MONITORS: the one, handle 1

const MONITORINFO = w.MONITORINFO;
const MONITORINFOEXW = extern struct { info: MONITORINFO, szDevice: [32]u16 };
const MONITORINFOEXA = extern struct { info: MONITORINFO, szDevice: [32]u8 };
const MONITORINFOF_PRIMARY = 1;
const device = "\\\\.\\DISPLAY1";

fn screenRect() Rect {
    return .{ .right = core.info.width, .bottom = core.info.height };
}

fn workRect() Rect {
    const r = core.info.work;
    return if (r.isEmpty()) screenRect() else r;
}

pub fn MonitorFromWindow(_: HWND, _: DWORD) callconv(cc) HANDLE {
    return if (core.ensure()) 1 else 0;
}

pub fn MonitorFromPoint(_: w.POINT, _: DWORD) callconv(cc) HANDLE {
    return if (core.ensure()) 1 else 0;
}

pub fn MonitorFromRect(_: ?*const w.RECT, _: DWORD) callconv(cc) HANDLE {
    return if (core.ensure()) 1 else 0;
}

fn monitorInfo(m: HANDLE, mi: ?*MONITORINFO, wide: bool) BOOL {
    const p = mi orelse return 0;
    if (m != 1 or !core.ensure()) return 0;
    const size = p.cbSize;
    p.rcMonitor = screenRect();
    p.rcWork = workRect();
    p.dwFlags = MONITORINFOF_PRIMARY;
    if (wide and size >= @sizeOf(MONITORINFOEXW)) {
        const ex: *MONITORINFOEXW = @ptrCast(p);
        ex.szDevice = std.mem.zeroes([32]u16);
        for (device, 0..) |c, i| ex.szDevice[i] = c;
    } else if (!wide and size >= @sizeOf(MONITORINFOEXA)) {
        const ex: *MONITORINFOEXA = @ptrCast(p);
        ex.szDevice = std.mem.zeroes([32]u8);
        @memcpy(ex.szDevice[0..device.len], device);
    }
    return 1;
}

pub fn GetMonitorInfoW(m: HANDLE, mi: ?*MONITORINFO) callconv(cc) BOOL {
    return monitorInfo(m, mi, true);
}

pub fn GetMonitorInfoA(m: HANDLE, mi: ?*MONITORINFO) callconv(cc) BOOL {
    return monitorInfo(m, mi, false);
}

// THE POINTER: where it is now, not where the last message saw it

pub fn GetCursorPos(p: ?*w.POINT) callconv(cc) BOOL {
    const out = p orelse return 0;
    if (!core.ensure()) return 0;
    out.* = core.pointerNow();
    return 1;
}

// Only for the active window's program
pub fn SetCursorPos(x: i32, y: i32) callconv(cc) BOOL {
    const z = (core.active orelse return 0).top().zw orelse return 0;
    core.client.movePointer(&z, x - z.x, y - z.y) catch return 0;
    core.pointer = .{ .x = x, .y = y };
    return 1;
}

pub fn GetPhysicalCursorPos(p: ?*w.POINT) callconv(cc) BOOL {
    return GetCursorPos(p);
}

// The top-level window of this program at a point (the last shown
// on top), then its child there
pub fn WindowFromPoint(p: w.POINT) callconv(cc) HWND {
    var i = core.slots.items.len;
    while (i > 0) {
        i -= 1;
        const x = core.slots.items[i] orelse continue;
        if (x.dead or !x.visible) continue;
        const z = x.zw orelse continue;
        const r = Rect.xywh(z.x, z.y, z.surface.width, z.surface.height);
        if (!r.contains(p.x, p.y)) continue;
        const o = x.origin();
        const at = core.childAt(x, p.x - z.x - o[0], p.y - z.y - o[1]);
        return at.wnd.hwnd;
    }
    return 0;
}

const CWP_SKIPINVISIBLE = 0x0001;
const CWP_SKIPDISABLED = 0x0002;
const CWP_SKIPTRANSPARENT = 0x0004;

// A direct child at a point of h's client area; h itself when inside
// it and none is there, 0 outside
pub fn ChildWindowFromPointEx(h: HWND, p: w.POINT, flags: UINT) callconv(cc) HWND {
    const x = core.wndOf(h) orelse return 0;
    if (!x.clientRect().contains(p.x, p.y)) return 0;
    for (x.children.items) |c| {
        if (flags & CWP_SKIPINVISIBLE != 0 and !c.visible) continue;
        if (flags & CWP_SKIPDISABLED != 0 and !c.enabled) continue;
        // WS_EX_TRANSPARENT:
        if (flags & CWP_SKIPTRANSPARENT != 0 and c.ex & 0x20 != 0) continue;
        if (c.rect.contains(p.x, p.y)) return c.hwnd;
    }
    return h;
}

pub fn ChildWindowFromPoint(h: HWND, p: w.POINT) callconv(cc) HWND {
    return ChildWindowFromPointEx(h, p, 0);
}

pub fn RealChildWindowFromPoint(h: HWND, p: w.POINT) callconv(cc) HWND {
    return ChildWindowFromPointEx(h, p, CWP_SKIPINVISIBLE);
}

// PLACEMENT

const WINDOWPLACEMENT = w.WINDOWPLACEMENT;

pub fn IsZoomed(h: HWND) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    return @intFromBool(x.normal != null or x.zoomed != null);
}

// Windows' rcNormalPosition is in work-area coordinates: here the
// work area's corner is subtracted as there
pub fn GetWindowPlacement(h: HWND, p: ?*WINDOWPLACEMENT) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    const wp = p orelse return 0;
    const r = x.normal orelse x.zoomed orelse core.currentRect(x);
    const off = if (x.zw != null) workRect() else Rect{};
    wp.flags = 0;
    wp.showCmd = if (!x.visible) w.SW_HIDE else if (x.normal != null or x.zoomed != null) w.SW_SHOWMAXIMIZED else w.SW_SHOWNORMAL;
    wp.ptMinPosition = .{ .x = -1, .y = -1 };
    wp.ptMaxPosition = .{ .x = -1, .y = -1 };
    wp.rcNormalPosition = r.offset(-off.left, -off.top);
    return 1;
}

pub fn SetWindowPlacement(h: HWND, p: ?*const WINDOWPLACEMENT) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    const wp = p orelse return 0;
    const off = if (x.zw != null) workRect() else Rect{};
    const r = wp.rcNormalPosition.offset(off.left, off.top);
    if (x.zoomed != null) {
        x.zoomed = r;
    } else if (x.normal != null) {
        x.normal = r;
    } else if (!r.isEmpty()) {
        const old = core.currentRect(x);
        core.place(x, r, r.width() != old.width() or r.height() != old.height(), r.left != old.left or r.top != old.top);
    }
    _ = core.ShowWindow(h, @intCast(wp.showCmd));
    return 1;
}

// CLASSES' RECORDS

fn classInfo(name: usize, ansi: bool, out: *w.WNDCLASSW) ?*core.Class {
    const c = core.findClass(name, ansi) orelse return null;
    out.* = .{
        .style = c.style,
        .lpfnWndProc = c.proc,
        .cbClsExtra = 0,
        .cbWndExtra = c.extra,
        .hInstance = 0,
        .hIcon = 0,
        .hCursor = 1,
        .hbrBackground = c.brush,
        .lpszMenuName = 0,
        .lpszClassName = name,
    };
    return c;
}

pub fn GetClassInfoW(_: HANDLE, name: usize, out: ?*w.WNDCLASSW) callconv(cc) BOOL {
    const c = classInfo(name, false, out orelse return 0) orelse return 0;
    return c.atom;
}

pub fn GetClassInfoA(_: HANDLE, name: usize, out: ?*w.WNDCLASSW) callconv(cc) BOOL {
    const c = classInfo(name, true, out orelse return 0) orelse return 0;
    return c.atom;
}

pub fn GetClassInfoExW(_: HANDLE, name: usize, out: ?*w.WNDCLASSEXW) callconv(cc) BOOL {
    const o = out orelse return 0;
    var wc: w.WNDCLASSW = undefined;
    const c = classInfo(name, false, &wc) orelse return 0;
    o.* = .{ .cbSize = @sizeOf(w.WNDCLASSEXW), .style = wc.style, .lpfnWndProc = wc.lpfnWndProc, .cbClsExtra = 0, .cbWndExtra = wc.cbWndExtra, .hInstance = 0, .hIcon = 0, .hCursor = 1, .hbrBackground = wc.hbrBackground, .lpszMenuName = 0, .lpszClassName = name, .hIconSm = 0 };
    return c.atom;
}

pub fn GetClassInfoExA(_: HANDLE, name: usize, out: ?*w.WNDCLASSEXW) callconv(cc) BOOL {
    const o = out orelse return 0;
    var wc: w.WNDCLASSW = undefined;
    const c = classInfo(name, true, &wc) orelse return 0;
    o.* = .{ .cbSize = @sizeOf(w.WNDCLASSEXW), .style = wc.style, .lpfnWndProc = wc.lpfnWndProc, .cbClsExtra = 0, .cbWndExtra = wc.cbWndExtra, .hInstance = 0, .hIcon = 0, .hCursor = 1, .hbrBackground = wc.hbrBackground, .lpszMenuName = 0, .lpszClassName = name, .hIconSm = 0 };
    return c.atom;
}

// KEYS: set 1 scan codes and virtual keys, the US layout's characters

const MAPVK_VK_TO_VSC = 0;
const MAPVK_VSC_TO_VK = 1;
const MAPVK_VK_TO_CHAR = 2;
const MAPVK_VSC_TO_VK_EX = 3;
const MAPVK_VK_TO_VSC_EX = 4;

pub fn MapVirtualKeyW(code: UINT, kind: UINT) callconv(cc) UINT {
    switch (kind) {
        MAPVK_VSC_TO_VK, MAPVK_VSC_TO_VK_EX => return w.virtualKey(@truncate(code)),
        MAPVK_VK_TO_VSC, MAPVK_VK_TO_VSC_EX => {
            var sc: u16 = 1;
            while (sc < 0x80) : (sc += 1) if (w.virtualKey(sc) == code) return sc;
            sc = 0xE001;
            while (sc < 0xE080) : (sc += 1) if (w.virtualKey(sc) == code) return if (kind == MAPVK_VK_TO_VSC_EX) sc else sc & 0xFF;
            return 0;
        },
        MAPVK_VK_TO_CHAR => return switch (code) {
            '0'...'9', 'A'...'Z', ' ' => code,
            0xBA => ';',
            0xBB => '=',
            0xBC => ',',
            0xBD => '-',
            0xBE => '.',
            0xBF => '/',
            0xC0 => '`',
            0xDB => '[',
            0xDC => '\\',
            0xDD => ']',
            0xDE => '\'',
            0x6A => '*',
            0x6B => '+',
            0x6D => '-',
            0x6E => '.',
            0x6F => '/',
            0x60...0x69 => '0' + code - 0x60,
            else => 0,
        },
        else => return 0,
    }
}

pub fn MapVirtualKeyA(code: UINT, kind: UINT) callconv(cc) UINT {
    return MapVirtualKeyW(code, kind);
}

// DIALOG UNITS: the dialog font's average width and height (a 9
// point UI font at 96 DPI: 7 x 15, Windows' "Segoe UI" 9 pt)
pub fn GetDialogBaseUnits() callconv(cc) i32 {
    return 15 << 16 | 7;
}

// BITMAPS AND IMAGES from the program's resources (RT_BITMAP: a DIB
// without its file header); icons: icons.zig's; cursors: ZWIN's
// shapes (programs' own: the arrow)

const RT_BITMAP = 2;
const IMAGE_BITMAP = 0;
const IMAGE_ICON = 1;
const IMAGE_CURSOR = 2;
const LR_DEFAULTSIZE = 0x40;
const LR_LOADFROMFILE = 0x0010;

var kernel: ?*const zdos.kernel_api.Api = null;

fn resource(inst: HANDLE, name: usize, kind: usize, wide: bool) ?[]const u8 {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return null;
    const k = kernel.?;
    const r = if (wide) k.FindResourceW(inst, @ptrFromInt(name), @ptrFromInt(kind)) else k.FindResourceA(inst, @ptrFromInt(name), @ptrFromInt(kind));
    if (r == 0) return null;
    const p: [*]const u8 = @ptrCast(k.LockResource(k.LoadResource(inst, r)) orelse return null);
    return p[0..k.SizeofResource(inst, r)];
}

const BIH = zdos.gdi_api.BITMAPINFOHEADER;

// A packed DIB (header, colors, bits) as a bitmap
fn dibBitmap(d: []const u8) HANDLE {
    return dibBitmapAs(d, 0);
}

const LR_LOADTRANSPARENT = 0x20;
const LR_LOADMAP3DCOLORS = 0x1000;

// flags: LoadImage's LR_LOADMAP3DCOLORS (the greys 128, 192, 223 of
// the colour table the system's shadow, face and light) and
// LR_LOADTRANSPARENT (the top left pixel's entry the window's colour,
// the face's with both), as Windows': colour tables only (8 bits or
// fewer), on a copy
fn dibBitmapAs(d: []const u8, flags: UINT) HANDLE {
    if (d.len < @sizeOf(BIH) or !core.ensure()) return 0;
    const h: *align(1) const BIH = @ptrCast(d.ptr);
    var colors: usize = 0;
    if (h.biCompression == 3) colors = 12 else if (h.biClrUsed != 0) colors = h.biClrUsed * 4 else if (h.biBitCount <= 8) colors = (@as(usize, 1) << @intCast(h.biBitCount)) * 4;
    const at = h.biSize + colors;
    if (at > d.len) return 0;
    const mapped = flags & (LR_LOADMAP3DCOLORS | LR_LOADTRANSPARENT) != 0 and h.biBitCount <= 8 and h.biCompression == 0 and colors > 0;
    // CBM_INIT:
    if (!mapped) return core.gdi_t.CreateDIBitmap(0, h, 4, d.ptr + at, h, 0);
    const copy = core.a.dupe(u8, d) catch return core.gdi_t.CreateDIBitmap(0, h, 4, d.ptr + at, h, 0);
    defer core.a.free(copy);
    const table = copy[h.biSize..at];
    const g = core.gdi_t;
    if (flags & LR_LOADMAP3DCOLORS != 0) {
        var k: usize = 0;
        while (k + 4 <= table.len) : (k += 4) {
            const b = table[k];
            // a grey: B = G = R:
            if (table[k + 1] != b or table[k + 2] != b) continue;
            const sys: i32 = switch (b) {
                128 => 16, // COLOR_3DSHADOW
                192 => 15, // COLOR_3DFACE
                223 => 22, // COLOR_3DLIGHT
                else => continue,
            };
            putColor(table[k..][0..4], g.zdos_gdi_sys_color(sys));
        }
    }
    if (flags & LR_LOADTRANSPARENT != 0) {
        // the top left pixel: the last row's first for a bottom-up DIB:
        const bpp: usize = h.biBitCount;
        const width: usize = @intCast(@max(h.biWidth, 1));
        const rows: usize = @intCast(@abs(h.biHeight));
        const stride = ((width * bpp + 31) / 32) * 4;
        const row: usize = if (h.biHeight > 0) rows -| 1 else 0;
        const at_px = at + row * stride;
        if (at_px < copy.len) {
            const byte = copy[at_px];
            const index: usize = switch (bpp) {
                1 => byte >> 7,
                4 => byte >> 4,
                else => byte,
            };
            if (index * 4 + 4 <= table.len) putColor(table[index * 4 ..][0..4], g.zdos_gdi_sys_color(if (flags & LR_LOADMAP3DCOLORS != 0) 15 else 5)); // COLOR_3DFACE, COLOR_WINDOW
        }
    }
    const hc: *align(1) const BIH = @ptrCast(copy.ptr);
    return g.CreateDIBitmap(0, hc, 4, copy.ptr + at, hc, 0);
}

// A COLORREF (0x00BBGGRR) into an RGBQUAD (B, G, R, 0)
fn putColor(q: *[4]u8, c: u32) void {
    q[0] = @truncate(c >> 16);
    q[1] = @truncate(c >> 8);
    q[2] = @truncate(c);
    q[3] = 0;
}

pub fn LoadBitmapW(inst: HANDLE, name: usize) callconv(cc) HANDLE {
    return dibBitmap(resource(inst, name, RT_BITMAP, true) orelse return 0);
}

pub fn LoadBitmapA(inst: HANDLE, name: usize) callconv(cc) HANDLE {
    return dibBitmap(resource(inst, name, RT_BITMAP, false) orelse return 0);
}

// A .bmp file: its BITMAPFILEHEADER (14 bytes) first
fn bmpFile(path: []const u8) HANDLE {
    const f = zdos.open(path, .read) catch return 0;
    defer f.close();
    const size = f.size() catch return 0;
    if (size < 14 + @sizeOf(BIH) or size > 64 << 20) return 0;
    const buf = core.a.alloc(u8, @intCast(size)) catch return 0;
    defer core.a.free(buf);
    if ((f.read(buf) catch 0) != buf.len or buf[0] != 'B' or buf[1] != 'M') return 0;
    return dibBitmap(buf[14..]);
}

fn loadImage(inst: HANDLE, name: usize, kind: UINT, cx: i32, cy: i32, flags: UINT, wide: bool) HANDLE {
    // cursors: the system's shapes (OCR_ numbers as IDC_'s):
    if (kind == IMAGE_CURSOR) {
        // 0 without LR_DEFAULTSIZE: the image's own size:
        const size = if (cx > 0) cx else if (flags & LR_DEFAULTSIZE != 0) core.GetSystemMetrics(w.SM_CXCURSOR) else 0;
        if (flags & LR_LOADFROMFILE != 0) {
            var buf: [600]u8 = undefined;
            const path = if (wide) w.fromWide(@ptrFromInt(name), -1, &buf) else std.mem.span(@as([*:0]const u8, @ptrFromInt(name)));
            const h = icons.cursorFromFile(path, size);
            return if (h != 0) h else 1;
        }
        if (inst == 0) return core.systemCursor(name);
        const h = icons.cursorFromResource(inst, name, wide, size);
        return if (h != 0) h else 1;
    }
    if (kind > IMAGE_CURSOR) return 1;
    if (flags & LR_LOADFROMFILE != 0) {
        var buf: [600]u8 = undefined;
        const path = if (wide) w.fromWide(@ptrFromInt(name), -1, &buf) else std.mem.span(@as([*:0]const u8, @ptrFromInt(name)));
        return if (kind == IMAGE_ICON) icons.fromFile(path, cx, cy, flags) else sized(bmpFile(path), cx, cy);
    }
    if (kind == IMAGE_ICON) {
        // the system's (no module, an id): IDI_'s signs at the size:
        if (inst == 0 and name < 0x10000) return icons.systemIcon(name, if (cx > 0) cx else core.GetSystemMetrics(11));
        return icons.fromResource(inst, name, cx, cy, flags, wide);
    }
    return sized(dibBitmapAs(resource(inst, name, RT_BITMAP, wide) orelse return 0, flags), cx, cy);
}

// LoadImage's cx, cy for a bitmap: stretched to them (0: its own),
// pixel for pixel (COLORONCOLOR: a masked colour stays exact, as
// toolbars' ImageList_AddMasked want)
const BITMAP = extern struct { bmType: i32, bmWidth: i32, bmHeight: i32, bmWidthBytes: i32, bmPlanes: u16, bmBitsPixel: u16, bmBits: ?*anyopaque };

fn sized(h: HANDLE, cx: i32, cy: i32) HANDLE {
    if (h == 0 or (cx <= 0 and cy <= 0)) return h;
    const g = core.gdi_t;
    var bm: BITMAP = undefined;
    if (g.GetObjectW(h, @sizeOf(BITMAP), &bm) == 0) return h;
    const w_: i32 = if (cx > 0) cx else bm.bmWidth;
    const h_: i32 = if (cy > 0) cy else @intCast(@abs(bm.bmHeight));
    if (w_ == bm.bmWidth and h_ == @as(i32, @intCast(@abs(bm.bmHeight)))) return h;
    const src = g.CreateCompatibleDC(0);
    const dst = g.CreateCompatibleDC(0);
    defer _ = g.DeleteDC(src);
    defer _ = g.DeleteDC(dst);
    const out = g.CreateCompatibleBitmap(src, w_, h_);
    if (out == 0) return h;
    const old_s = g.SelectObject(src, h);
    const old_d = g.SelectObject(dst, out);
    _ = g.SetStretchBltMode(dst, 3); // COLORONCOLOR
    _ = g.StretchBlt(dst, 0, 0, w_, h_, src, 0, 0, bm.bmWidth, @intCast(@abs(bm.bmHeight)), 0x00CC0020); // SRCCOPY
    _ = g.SelectObject(src, old_s);
    _ = g.SelectObject(dst, old_d);
    _ = g.DeleteObject(h);
    return out;
}

pub fn LoadImageW(inst: HANDLE, name: usize, kind: UINT, cx: i32, cy: i32, flags: UINT) callconv(cc) HANDLE {
    return loadImage(inst, name, kind, cx, cy, flags, true);
}

pub fn LoadImageA(inst: HANDLE, name: usize, kind: UINT, cx: i32, cy: i32, flags: UINT) callconv(cc) HANDLE {
    return loadImage(inst, name, kind, cx, cy, flags, false);
}

pub fn DestroyIcon(h: HANDLE) callconv(cc) BOOL {
    icons.destroy(h);
    return 1;
}

pub fn DestroyCursor(h: HANDLE) callconv(cc) BOOL {
    return icons.destroyCursor(h);
}

pub fn CopyIcon(h: HANDLE) callconv(cc) HANDLE {
    return icons.copy(h, 0, 0);
}

pub fn CopyImage(h: HANDLE, kind: UINT, cx: i32, cy: i32, _: UINT) callconv(cc) HANDLE {
    return if (kind == IMAGE_ICON or kind == IMAGE_CURSOR) icons.copy(h, cx, cy) else h;
}

// GDI and USER objects in use: not counted here
pub fn GetGuiResources(_: HANDLE, _: DWORD) callconv(cc) DWORD {
    return 0;
}

// Another program's start: nothing to wait for (0: it's ready)
pub fn WaitForInputIdle(_: HANDLE, _: DWORD) callconv(cc) DWORD {
    return 0;
}

// MONITORS: the one screen (1); a DC's: the screen's area
pub fn EnumDisplayMonitors(dc: w.HDC, clip: ?*const w.RECT, f: ?*const fn (w.HANDLE, w.HDC, *w.RECT, w.LPARAM) callconv(cc) w.BOOL, data: w.LPARAM) callconv(cc) w.BOOL {
    const call = f orelse return 0;
    if (!core.ensure()) return 0;
    const sr = screenRect();
    var r: w.RECT = .{ .left = sr.left, .top = sr.top, .right = sr.right, .bottom = sr.bottom };
    if (clip) |c| {
        r.left = @max(r.left, c.left);
        r.top = @max(r.top, c.top);
        r.right = @min(r.right, c.right);
        r.bottom = @min(r.bottom, c.bottom);
        if (r.left >= r.right or r.top >= r.bottom) return 1;
    }
    _ = call(1, dc, &r, data);
    return 1;
}

// No privilege levels between windows here: every message passes
pub const CHANGEFILTERSTRUCT = extern struct { cbSize: u32, ExtStatus: u32 };

pub fn ChangeWindowMessageFilterEx(_: HWND, _: u32, _: u32, info: ?*anyopaque) callconv(cc) w.BOOL {
    if (info) |p| @as(*CHANGEFILTERSTRUCT, @ptrCast(@alignCast(p))).ExtStatus = 0;
    return 1;
}

pub fn ChangeWindowMessageFilter(_: u32, _: u32) callconv(cc) w.BOOL {
    return 1;
}

// A DC by flags: the whole window's (DCX_WINDOW), else the client's
pub fn GetDCEx(h: HWND, _: w.HANDLE, flags: u32) callconv(cc) w.HDC {
    return if (flags & 0x1 != 0) @import("wins.zig").GetWindowDC(h) else core.GetDC(h);
}
