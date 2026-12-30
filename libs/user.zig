// USER.ZDL: Win32's windows and messages (user32's) on ZWIN.
// One copy per program; one message queue, for the thread that uses it.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const gdi = zdos.gdi;
const zwin = zdos.zwin;
const w = zdos.win32;
const Api = zdos.user_api.Api;
const GdiApi = zdos.gdi_api.Api;
const controls = @import("user/controls.zig");
const icons = @import("user/icons.zig");
const menus = @import("user/menus.zig");
const dialogs = @import("user/dialogs.zig");
const clipboard = @import("user/clipboard.zig");
const scroll = @import("user/scroll.zig");
const common = @import("user/common.zig");
const charcase = @import("user/chars.zig");
const resources = @import("user/resources.zig");
const screen = @import("user/screen.zig");
const rects = @import("user/rects.zig");
const mdi = @import("user/mdi.zig");
const wins = @import("user/wins.zig");
const caret = @import("user/caret.zig");
const input = @import("user/input.zig");
const drawing = @import("user/drawing.zig");
const wsprintf = @import("user/wsprintf.zig");
const older = @import("user/older.zig");
const layered = @import("user/layered.zig");
const extras = @import("user/extras.zig");

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("user/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 3, 3, 0 };

pub const cc = w.cc;
const HWND = w.HWND;
const HDC = w.HDC;
const HANDLE = w.HANDLE;
const BOOL = w.BOOL;
const UINT = w.UINT;
const DWORD = w.DWORD;
const ATOM = w.ATOM;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;
pub const Rect = gdi.Rect;
pub const Theme = gdi.Theme;

// WIN32'S SIZES: Windows' at 96 DPI (Segoe UI 9), the programs'
// layouts made for them (ZDOS's own UI keeps Theme's)
pub const Win = struct {
    pub const text_size = 12; // the message font, 9 points
    pub const menu_row = 20; // a menu's item
    pub const check_size = 13; // SM_CXMENUCHECK
    pub const check_gap = 4; // a check box's box to its text
};
pub const a = zdos.allocator;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(40000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| {
        const M = for (.{ @This(), menus, dialogs, clipboard, scroll, common, charcase, resources, screen, rects, wins, caret, input, drawing, mdi, controls, icons, wsprintf, older, layered, extras }) |m| {
            if (@hasDecl(m, f.name)) break m;
        } else @compileError("no " ++ f.name);
        @field(t, f.name) = &@field(M, f.name);
    }
    break :blk t;
};

// THE CONNECTION: ZWIN, GDI.ZDL and the screen, on first use

pub var client: zwin.Client = undefined;
pub var gdi_t: *const GdiApi = undefined;
pub var info: zwin.Reply = .{};
pub var screen_dpi: u32 = 96; // ZWIN's, a DPI-unaware program's too
pub var theme: *const Theme = &gdi.dark; // the system's
// The program's own look, as it asked (its title bars' DWM calls,
// UXTHEME's preferred app mode); null: the system's
pub var app_dark: ?bool = null;
// It handles dark mode itself (it asked for a look): its system colors
// light, as Windows keeps them in dark mode
var aware = false;
// Focus rings once the keyboard moved the focus, till a click
pub var cues = false;
pub var ready = false;

// A GUI program that says it knows no DPI: its windows in 96 DPI
// pixels, scaled by ZWIN
var unaware = false;
var made_aware = false; // SetProcessDPIAware's, over the flags

fn readFlags() void {
    defer if (made_aware) {
        unaware = false;
    };
    var pb: [300]u8 = undefined;
    const f = zdos.open(zdos.programPath(&pb), .read) catch return;
    defer f.close();
    var h: [16]u8 = undefined;
    if ((f.read(&h) catch 0) < 16) return;
    const flags: zdos.ProgramFlags = @bitCast(std.mem.readInt(u32, h[12..16], .little));
    unaware = flags.kind != .text and flags.dpi == .unaware;
}

fn IsProcessDPIAware() callconv(cc) BOOL {
    if (!ready) readFlags();
    return @intFromBool(!unaware);
}

// Windows made from now on in screen pixels
fn SetProcessDPIAware() callconv(cc) BOOL {
    made_aware = true;
    if (unaware and ready) info = client.info() catch info;
    unaware = false;
    if (ready) tellScreen();
    return 1;
}

// AWARENESS CONTEXTS: Windows' pseudo handles (-1 unaware ... -5
// unaware, GDI scaled); aware ones all as SetProcessDPIAware, the
// one asked for told back (one screen: per monitor = system)
var context: isize = 0; // the aware one set; 0: none

fn validContext(c: isize) bool {
    return c <= -1 and c >= -5;
}

fn contextNow() isize {
    if (!ready) readFlags();
    if (unaware) return -1;
    return if (context != 0) context else -2;
}

fn SetProcessDpiAwarenessContext(c: isize) callconv(cc) BOOL {
    if (!validContext(c)) {
        setError(87); // ERROR_INVALID_PARAMETER
        return 0;
    }
    if (c == -1 or c == -5) {
        if (contextNow() == -1) return 1;
        setError(5); // ERROR_ACCESS_DENIED: aware already
        return 0;
    }
    _ = SetProcessDPIAware();
    context = c;
    return 1;
}

// A thread's: the process's (the old one given back)
fn SetThreadDpiAwarenessContext(c: isize) callconv(cc) isize {
    if (!validContext(c)) {
        setError(87);
        return 0;
    }
    return contextNow();
}

fn GetThreadDpiAwarenessContext() callconv(cc) isize {
    return contextNow();
}

fn GetWindowDpiAwarenessContext(h: HWND) callconv(cc) isize {
    _ = wndOf(h) orelse return 0;
    return contextNow();
}

// DPI_AWARENESS: -1 invalid, 0 unaware, 1 system, 2 per monitor
fn GetAwarenessFromDpiAwarenessContext(c: isize) callconv(cc) i32 {
    return switch (c) {
        -1, -5 => 0,
        -2 => 1,
        -3, -4 => 2,
        else => -1,
    };
}

fn AreDpiAwarenessContextsEqual(a1: isize, a2: isize) callconv(cc) BOOL {
    return @intFromBool(validContext(a1) and a1 == a2);
}

fn IsValidDpiAwarenessContext(c: isize) callconv(cc) BOOL {
    return @intFromBool(validContext(c));
}

fn GetDpiAwarenessContextForProcess(_: HANDLE) callconv(cc) isize {
    return contextNow();
}

// GDI.ZDL alone (user32's drawing, FillRect ..., needs no ZWIN)
var gdi_loaded = false;

pub fn gdiTable() ?*const GdiApi {
    if (!gdi_loaded) {
        gdi_t = zdos.library(GdiApi, "GDI") catch return null;
        gdi_loaded = true;
    }
    return gdi_t;
}

pub fn ensure() bool {
    if (ready) return true;
    readFlags();
    _ = gdiTable() orelse return false;
    client = zwin.Client.connect() catch return false;
    info = client.info() catch return false;
    screen_dpi = info.dpi;
    if (unaware) info.dpi = 96;
    if (client.look()) |lk| applyTheme(lk.light) else |_| {}
    queue_mutex = zdos.system.Mutex.create() catch null;
    ready = true;
    tellScreen();
    return true;
}

// For GDI: the screen as this program sees it
fn tellScreen() void {
    gdi_t.zdos_gdi_screen(info.width, info.height, info.dpi);
}

// WM_SETTINGCHANGE's text for a theme change (as Windows' colours')
const immersive = std.unicode.utf8ToUtf16LeStringLiteral("ImmersiveColorSet");

fn applyTheme(light: bool) void {
    theme = if (light) &gdi.light else &gdi.dark;
    gdi_t.zdos_gdi_dark(@intFromBool(sysTheme() == &gdi.dark));
}

// GDI's look: its system colors and the DCs of windows in it
fn sysTheme() *const Theme {
    return if (aware) &gdi.light else theme;
}

// The program's look: its own, else the system's (its windows that
// set none; their system colors sysTheme's)
pub fn appTheme() *const Theme {
    const d = app_dark orelse return theme;
    return if (d) &gdi.dark else &gdi.light;
}

// keep: the look as it is (the program only told it handles it)
fn setAppDark(want: ?bool, keep: bool) void {
    const new = if (keep) app_dark else want;
    if (aware and std.meta.eql(app_dark, new)) return;
    aware = true;
    app_dark = new;
    if (!ready) return;
    gdi_t.zdos_gdi_dark(@intFromBool(sysTheme() == &gdi.dark));
    for (slots.items) |s_| {
        const x = s_ orelse continue;
        if (x.dead or x.parent != null) continue;
        invalidateTree(x);
        if (x.zw != null) menus.drawBar(x);
    }
}

// A window's look: as a program set it for the window (SetWindowTheme's
// DarkMode_* classes), else the program's
pub fn themeOf(x: *const Wnd) *const Theme {
    // the nearest look a program set (the control's, its dialog's
    // ...), else the program's:
    var c: ?*const Wnd = x;
    while (c) |n| : (c = n.parent) {
        if (n.dark) |d| return if (d) &gdi.dark else &gdi.light;
    }
    return appTheme();
}

// A DC's look (DcSetup): 0 as GDI's (the program's), 1 dark, 2 light
fn lookOf(x: *const Wnd) u32 {
    const t = themeOf(x);
    if (t == sysTheme()) return 0;
    return if (t == &gdi.dark) 1 else 2;
}

// A window's look; no window: the system's (UXTHEME's and the
// registry's answers)
pub fn zdos_user_look(h: HWND) callconv(cc) BOOL {
    const x = wndOf(h) orelse return @intFromBool(theme == &gdi.dark);
    return @intFromBool(themeOf(x) == &gdi.dark);
}

// UXTHEME's and DWMAPI's: a window drawn dark or not, as Windows' dark
// mode draws controls given its dark theme classes; a top-level one:
// its menu bar and menus. on's bit 4 (DWMAPI's): its title bar and
// the program's look, not its client area (as Windows); without a
// window: the program's look alone, 2 kept (UXTHEME's app mode)
pub fn zdos_user_dark(h: HWND, on: BOOL) callconv(cc) BOOL {
    // 1 dark, 0 light, 2 the system's (its parent's):
    const how = on & 3;
    const want: ?bool = if (how == 2) null else how != 0;
    const x = wndOf(h) orelse {
        if (h != 0 or on & 4 == 0) return 0;
        setAppDark(want, how == 2);
        return 1;
    };
    if (on & 4 != 0) {
        if (x.zw) |*z| client.setFrameLook(z, want) catch {};
        setAppDark(want, false);
        return 1;
    }
    if (std.meta.eql(x.dark, want)) return 1;
    x.dark = want;
    invalidateTree(x);
    if (x.zw != null) menus.drawBar(x);
    return 1;
}

pub fn scale() gdi.Scale {
    return .{ .dpi = info.dpi };
}

// CLASSES

pub const Class = struct {
    name: [64]u8 = undefined, // UTF-8
    name_len: usize = 0,
    atom: ATOM,
    style: u32,
    proc: w.WNDPROC,
    ansi: bool,
    extra: i32,
    brush: HANDLE,
    cursor: HANDLE = 1, // WM_SETCURSOR's in its client area (0: none)
    builtin: bool = false, // scrolls itself: no window bars
    menu_id: usize = 0, // lpszMenuName: a number, or menu_name's (UTF-16)
    menu_name: [64]u16 = undefined,

    // The menu its top-level windows get, from the program's resources
    fn menuOf(c: *const Class, inst: HANDLE) HANDLE {
        if (c.menu_id == 0) return 0;
        const name: usize = if (c.menu_id < 0x10000) c.menu_id else @intFromPtr(&c.menu_name);
        return resources.LoadMenuW(inst, @ptrFromInt(name));
    }
};

var classes: std.ArrayListUnmanaged(Class) = .empty;
var next_atom: ATOM = 0xC000;

// A class name or atom (below 0x10000) as UTF-8
fn nameOf(p: usize, ansi: bool, buf: []u8) []const u8 {
    if (p < 0x10000) return std.fmt.bufPrint(buf, "#{d}", .{p}) catch "";
    if (ansi) return std.mem.span(@as([*:0]const u8, @ptrFromInt(p)));
    return w.fromWide(@ptrFromInt(p), -1, buf);
}

// Its class's own procedure (programs subclass windows: x.proc theirs)
pub fn classProc(x: *const Wnd) ?w.WNDPROC {
    const c = classOf(x) orelse return null;
    return c.proc;
}

fn classOf(x: *const Wnd) ?*Class {
    for (classes.items) |*c| if (c.atom == x.atom) return c;
    return null;
}

pub fn findClass(p: usize, ansi: bool) ?*Class {
    builtins();
    var buf: [256]u8 = undefined;
    for (classes.items) |*c| {
        if (p < 0x10000) {
            if (c.atom == p) return c;
            continue;
        }
        if (std.ascii.eqlIgnoreCase(c.name[0..c.name_len], nameOf(p, ansi, &buf))) return c;
    }
    return null;
}

// The program's id as KERNEL's GetCurrentProcessId tells it
pub fn processId() u32 {
    if (kernel_t == null) kernel_t = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return zdos.system.taskId();
    return kernel_t.?.GetCurrentProcessId();
}

// The calling thread's last error (KERNEL's SetLastError), as Windows'
// USER32 sets it for programs that check (a class registered twice)
pub fn setError(code: u32) void {
    if (kernel_t == null) kernel_t = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return;
    kernel_t.?.SetLastError(code);
}

const ERROR_INVALID_WINDOW_HANDLE = 1400;
const ERROR_CANNOT_FIND_WND_CLASS = 1407;
const ERROR_CLASS_ALREADY_EXISTS = 1410;

fn register(name_p: usize, style: u32, wndproc: ?w.WNDPROC, extra: i32, brush: HANDLE, ansi: bool, menu_p: usize, cursor_h: HANDLE) ATOM {
    const p = wndproc orelse return 0;
    if (findClass(name_p, ansi) != null) {
        setError(ERROR_CLASS_ALREADY_EXISTS);
        return 0;
    }
    var c: Class = .{ .atom = next_atom, .style = style, .proc = p, .ansi = ansi, .extra = @max(extra, 0), .brush = brush, .cursor = cursor_h };
    if (menu_p != 0 and menu_p < 0x10000) c.menu_id = menu_p else if (menu_p != 0) {
        var mb: [128]u8 = undefined;
        const m = if (ansi) std.mem.span(@as([*:0]const u8, @ptrFromInt(menu_p))) else w.fromWide(@ptrFromInt(menu_p), -1, &mb);
        const n = w.toWide(m, c.menu_name[0 .. c.menu_name.len - 1]);
        c.menu_name[n] = 0;
        c.menu_id = 1 << 16;
    }
    var buf: [256]u8 = undefined;
    const name = nameOf(name_p, ansi, &buf);
    c.name_len = @min(name.len, c.name.len);
    @memcpy(c.name[0..c.name_len], name[0..c.name_len]);
    classes.append(a, c) catch return 0;
    next_atom +%= 1;
    return c.atom;
}

// The built-in classes: BUTTON, STATIC, EDIT, LISTBOX, COMBOBOX
// (controls.zig) and dialogs' #32770 (dialogs.zig)
var builtins_done = false;

fn builtins() void {
    if (builtins_done) return;
    builtins_done = true;
    controls.register();
    dialogs.register();
    registerBuiltin("ScrollBar", w.CS_DBLCLKS, scroll.ctlProc, 0, 0);
}

pub fn registerBuiltin(name: []const u8, style: u32, wndproc: w.WNDPROC, extra: i32, brush: HANDLE) void {
    var c: Class = .{ .atom = next_atom, .style = style, .proc = wndproc, .ansi = false, .extra = extra, .brush = brush, .builtin = true };
    // text's I-beam, as Windows' edit controls:
    if (std.ascii.eqlIgnoreCase(name, "Edit") or std.ascii.startsWithIgnoreCase(name, "RichEdit")) c.cursor = systemCursor(32513);
    c.name_len = @min(name.len, c.name.len);
    @memcpy(c.name[0..c.name_len], name[0..c.name_len]);
    classes.append(a, c) catch return;
    next_atom +%= 1;
}

fn RegisterClassExW(wc: *const w.WNDCLASSEXW) callconv(cc) ATOM {
    return register(wc.lpszClassName, wc.style, wc.lpfnWndProc, wc.cbWndExtra, wc.hbrBackground, false, wc.lpszMenuName, wc.hCursor);
}

fn RegisterClassExA(wc: *const w.WNDCLASSEXW) callconv(cc) ATOM {
    return register(wc.lpszClassName, wc.style, wc.lpfnWndProc, wc.cbWndExtra, wc.hbrBackground, true, wc.lpszMenuName, wc.hCursor);
}

fn RegisterClassW(wc: *const w.WNDCLASSW) callconv(cc) ATOM {
    return register(wc.lpszClassName, wc.style, wc.lpfnWndProc, wc.cbWndExtra, wc.hbrBackground, false, wc.lpszMenuName, wc.hCursor);
}

fn RegisterClassA(wc: *const w.WNDCLASSW) callconv(cc) ATOM {
    return register(wc.lpszClassName, wc.style, wc.lpfnWndProc, wc.cbWndExtra, wc.hbrBackground, true, wc.lpszMenuName, wc.hCursor);
}

fn unregister(p: usize, ansi: bool) BOOL {
    const c = findClass(p, ansi) orelse return 0;
    const i = (@intFromPtr(c) - @intFromPtr(classes.items.ptr)) / @sizeOf(Class);
    _ = classes.orderedRemove(i);
    return 1;
}

fn UnregisterClassW(p: usize, _: HANDLE) callconv(cc) BOOL {
    return unregister(p, false);
}

fn UnregisterClassA(p: usize, _: HANDLE) callconv(cc) BOOL {
    return unregister(p, true);
}

// WINDOWS: a top-level one is a ZWIN window; a child is drawn into
// its top-level window's picture, clipped to itself

// A window's property (SetProp): a name (an atom, or UTF-8) and its handle
pub const Prop = struct { atom: usize, name: []u8, value: HANDLE };

pub const Wnd = struct {
    hwnd: HWND = 0,
    thread: u32 = 0, // the task (thread) that made it
    proc: w.WNDPROC,
    ansi: bool,
    class_style: u32,
    brush: HANDLE,
    style: u32,
    ex: u32,
    parent: ?*Wnd = null,
    // Windows' Z order: the first (made first) on top
    children: std.ArrayListUnmanaged(*Wnd) = .empty,
    rect: Rect = .{}, // a child's, in its parent's client area
    zw: ?zwin.Window = null, // a top-level one's
    title: [256]u8 = undefined,
    title_len: usize = 0,
    user: isize = 0,
    id: isize = 0,
    instance: HANDLE = 0,
    extra: []u8 = &.{},
    update: gdi.Region,
    erase: bool = false,
    begun: bool = false, // BeginPaint called (in the WM_PAINT dispatched)
    // dark or light as a program set it (zdos_user_dark), else the system's
    dark: ?bool = null,
    visible: bool = false,
    enabled: bool = true,
    dead: bool = false,
    track_leave: bool = false,
    focus: ?*Wnd = null, // a top-level one's last focus
    owner: ?*Wnd = null, // a top-level one's (dialogs)
    menu: HANDLE = 0, // a top-level one's menu bar
    data: ?*anyopaque = null, // a built-in class's state
    hfont: HANDLE = 0, // WM_SETFONT's
    vbar: ?scroll.Scroll = null, // WS_VSCROLL's, right of the client area
    normal: ?Rect = null, // a maximized one's rectangle before
    zoomed: ?Rect = null, // ZWIN maximized it: the rectangle before
    atom: ATOM = 0, // its class
    props: std.ArrayListUnmanaged(Prop) = .empty, // SetProp's
    hbar: ?scroll.Scroll = null, // WS_HSCROLL's, under it
    dirty: Rect = .{}, // a top-level one's: painted, not shown yet
    bars_due: bool = false, // its parent painted over its scroll bars or frame
    own_class: bool = false, // a child of a program's class: a frame of USER's
    rgn: HANDLE = 0, // SetWindowRgn's region (USER's now), 0 none
    // UpdateLayeredWindow gave its picture: no WM_PAINT draws over it
    layered_picture: bool = false,
    on_gpu: bool = false, // shows a texture (zdos_user_picture)
    help_id: DWORD = 0, // SetWindowContextHelpId's
    menu_rows: i32 = 1, // the menu bar's (menus.fitBar)

    // The menu bar's height: above the client area, in the picture
    pub fn menuHeight(self: *const Wnd) i32 {
        if (self.parent != null or self.menu == 0) return 0;
        return menus.barHeight(scale(), self.menu_rows);
    }

    pub fn top(self: *Wnd) *Wnd {
        var x = self;
        while (x.parent) |p| x = p;
        return x;
    }

    pub fn clientSize(self: *const Wnd) [2]i32 {
        const bars = scroll.room(self);
        if (self.zw) |z| return .{ @max(0, z.surface.width - bars[0]), @max(0, z.surface.height - self.menuHeight() - bars[1]) };
        const e = 2 * self.edge();
        return .{ @max(0, self.rect.width() - e - bars[0]), @max(0, self.rect.height() - e - bars[1]) };
    }

    // The frame round a program's class's child (WS_BORDER,
    // WS_EX_CLIENTEDGE, WS_EX_STATICEDGE), outside its client area
    // as Windows' (built-in controls draw their own, inside)
    pub fn edge(self: *const Wnd) i32 {
        if (!self.own_class) return 0;
        const s = scale();
        var e: i32 = 0;
        if (self.style & w.WS_CAPTION == w.WS_BORDER) e += s.line(1);
        if (self.ex & 0x200 != 0) e += 2 * s.line(1); // WS_EX_CLIENTEDGE
        if (self.ex & 0x20000 != 0) e += s.line(1); // WS_EX_STATICEDGE
        return e;
    }

    pub fn clientRect(self: *const Wnd) Rect {
        const sz = self.clientSize();
        return .{ .right = sz[0], .bottom = sz[1] };
    }

    // Its client area's 0, 0 in its top-level window's picture
    pub fn origin(self: *const Wnd) [2]i32 {
        var x: i32 = 0;
        var y: i32 = 0;
        var c: ?*const Wnd = self;
        while (c) |n| : (c = n.parent) {
            if (n.parent == null) {
                y += n.menuHeight();
                break;
            }
            x += n.rect.left + n.edge();
            y += n.rect.top + n.edge();
        }
        return .{ x, y };
    }

    pub fn shown(self: *const Wnd) bool {
        var c: ?*const Wnd = self;
        while (c) |n| : (c = n.parent) {
            if (!n.visible) return false;
        }
        return true;
    }

    pub fn dpi(self: *Wnd) u32 {
        return if (self.top().zw) |z| z.dpi else info.dpi;
    }
};

pub var slots: std.ArrayListUnmanaged(?*Wnd) = .empty;
var gens: std.ArrayListUnmanaged(u16) = .empty;
var dead_list: std.ArrayListUnmanaged(*Wnd) = .empty;
pub var focus: ?*Wnd = null;
pub var active: ?*Wnd = null;
pub var capture: ?*Wnd = null;
var hover: ?*Wnd = null;

pub fn wndOf(h: HWND) ?*Wnd {
    const i = h & 0xFFFFF;
    if (i == 0 or i > slots.items.len) return null;
    const x = slots.items[i - 1] orelse return null;
    if (x.hwnd != h or x.dead) return null;
    return x;
}

fn newHandle(x: *Wnd) bool {
    for (slots.items, 0..) |s, i| {
        if (s != null) continue;
        gens.items[i] +%= 1;
        slots.items[i] = x;
        x.hwnd = @as(usize, gens.items[i] & 0x7FF) << 20 | (i + 1);
        return true;
    }
    if (slots.items.len >= 0xFFFFF) return false;
    slots.append(a, x) catch return false;
    gens.append(a, 1) catch {
        _ = slots.pop();
        return false;
    };
    x.hwnd = @as(usize, 1) << 20 | slots.items.len;
    return true;
}

pub fn byZwin(id: u32) ?*Wnd {
    for (slots.items) |s| {
        const x = s orelse continue;
        if (x.dead) continue;
        if (x.zw) |z| if (z.id == id) return x;
    }
    return null;
}

fn frameMetrics(dpi: u32) struct { b: i32, title: i32 } {
    const s: gdi.Scale = .{ .dpi = dpi };
    return .{ .b = gdi.frame.border(s), .title = gdi.frame.titleHeight(s) };
}

fn framed(style: u32) bool {
    return style & w.WS_CAPTION == w.WS_CAPTION;
}

// The window rectangle around a client one (AdjustWindowRect)
pub fn outer(client_r: Rect, style: u32, dpi: u32, menu: bool) Rect {
    if (style & w.WS_CHILD != 0) return client_r;
    var r = client_r;
    if (menu) r.top -= (gdi.Scale{ .dpi = dpi }).px(menus.bar_height);
    if (!framed(style)) return r;
    const m = frameMetrics(dpi);
    return .{ .left = r.left - m.b, .top = r.top - m.b - m.title, .right = r.right + m.b, .bottom = r.bottom + m.b };
}

pub fn create(ex: DWORD, class_p: usize, title: []const u8, style_asked: DWORD, x: i32, y: i32, cx: i32, cy: i32, parent_h: HWND, menu: HANDLE, inst: HANDLE, param: usize, ansi: bool) HWND {
    if (!ensure()) return 0;
    const class = findClass(class_p, ansi) orelse {
        setError(ERROR_CANNOT_FIND_WND_CLASS);
        return 0;
    };
    // the desktop's children are top-level windows, as on Windows:
    const on_desktop = parent_h == desktop;
    const style = if (on_desktop) (style_asked & ~@as(DWORD, w.WS_CHILD)) | w.WS_POPUP else style_asked;
    const parent = if (parent_h != 0 and !on_desktop) wndOf(parent_h) else null;
    const child = style & w.WS_CHILD != 0;
    if (child and parent == null) return 0;
    const wn = a.create(Wnd) catch return 0;
    wn.* = .{
        .proc = class.proc,
        .ansi = class.ansi,
        .class_style = class.style,
        .brush = class.brush,
        .atom = class.atom,
        .style = style,
        .ex = ex,
        .update = gdi.Region.init(a),
        .instance = inst,
        .id = if (child) @bitCast(menu) else 0,
        .menu = if (child) 0 else if (menu != 0) menu else class.menuOf(inst),
        .own_class = child and !class.builtin,
        .vbar = if (style & w.WS_VSCROLL != 0 and !class.builtin) .{} else null,
        .hbar = if (style & w.WS_HSCROLL != 0 and !class.builtin) .{} else null,
    };
    wn.extra = a.alloc(u8, @intCast(class.extra)) catch &.{};
    @memset(wn.extra, 0);
    wn.title_len = @min(title.len, wn.title.len);
    @memcpy(wn.title[0..wn.title_len], title[0..wn.title_len]);
    if (!newHandle(wn)) {
        a.destroy(wn);
        return 0;
    }
    wn.thread = zdos.system.taskId();
    const s = scale();
    var cw = if (cx == w.CW_USEDEFAULT) s.px(480) else cx;
    const ch = if (cy == w.CW_USEDEFAULT or cx == w.CW_USEDEFAULT) s.px(320) else cy;
    if (child) {
        // CW_USEDEFAULT for a child: 0 (as Windows: no size till placed):
        if (cx == w.CW_USEDEFAULT) cw = 0;
        wn.parent = parent;
        wn.rect = Rect.xywh(if (x == w.CW_USEDEFAULT) 0 else x, if (y == w.CW_USEDEFAULT) 0 else y, cw, if (cx == w.CW_USEDEFAULT or cy == w.CW_USEDEFAULT) 0 else ch);
        parent.?.children.append(a, wn) catch {};
    } else {
        // the owner a top-level window (a child given: its own, as Windows'):
        wn.owner = if (parent) |p| p.top() else null;
        topWindow(wn, title, x, y, cx, cy) catch {
            dispose(wn);
            return 0;
        };
    }
    // the window's text, as WM_CREATE's readers want it: UTF-16 for a
    // Unicode window procedure, its bytes for an ANSI one:
    var name_w: [512]u16 = undefined;
    var name_a: [512]u8 = undefined;
    const name_p: usize = if (wn.ansi) blk: {
        const n = @min(wn.title_len, name_a.len - 1);
        @memcpy(name_a[0..n], wn.title[0..n]);
        name_a[n] = 0;
        break :blk @intFromPtr(&name_a);
    } else blk: {
        const n = zdos.win32.toWide(wn.title[0..wn.title_len], name_w[0 .. name_w.len - 1]);
        name_w[n] = 0;
        break :blk @intFromPtr(&name_w);
    };
    var cs: w.CREATESTRUCTW = .{
        .lpCreateParams = param,
        .hInstance = inst,
        .hMenu = menu,
        .hwndParent = parent_h,
        .cy = cy,
        .cx = cx,
        .y = y,
        .x = x,
        .style = @bitCast(style),
        .lpszName = name_p,
        .lpszClass = class_p,
        .dwExStyle = ex,
    };
    const h = wn.hwnd;
    // as Windows: WM_GETMINMAXINFO first for a sizing frame or an
    // overlapped window (programs set their least size there), then
    // WM_NCCREATE, WM_NCCALCSIZE (its client), WM_CREATE
    if (!child and (style & w.WS_THICKFRAME != 0 or style & w.WS_POPUP == 0)) askLimits(wn);
    if (send(wn, w.WM_NCCREATE, 0, @bitCast(@intFromPtr(&cs))) == 0 or wndOf(h) == null) {
        _ = DestroyWindow(h);
        return 0;
    }
    var nc = currentRect(wn);
    _ = send(wn, w.WM_NCCALCSIZE, 0, @bitCast(@intFromPtr(&nc)));
    if (wndOf(h) == null) return 0;
    if (send(wn, w.WM_CREATE, 0, @bitCast(@intFromPtr(&cs))) == -1 or wndOf(h) == null) {
        _ = DestroyWindow(h);
        return 0;
    }
    // WM_SIZE and WM_MOVE after WM_CREATE, as Windows sends them
    const sz = wn.clientSize();
    _ = send(wn, w.WM_SIZE, w.SIZE_RESTORED, w.makelparam(sz[0], sz[1]));
    if (wndOf(h) == null) return 0;
    const at: [2]i32 = if (wn.zw != null) screenOrigin(wn) else .{ wn.rect.left, wn.rect.top };
    _ = send(wn, w.WM_MOVE, 0, w.makelparam(at[0], at[1]));
    if (wndOf(h) == null) return 0;
    // the parent told (WM_PARENTNOTIFY), as Windows, unless
    // WS_EX_NOPARENTNOTIFY:
    if (wn.parent) |p| if (ex & 0x4 == 0) {
        _ = send(p, 0x0210, @as(WPARAM, w.WM_CREATE) | @as(WPARAM, @as(u16, @truncate(@as(usize, @bitCast(wn.id))))) << 16, @bitCast(h));
        if (wndOf(h) == null) return 0;
    };
    if (style & w.WS_VISIBLE != 0) {
        wn.style &= ~w.WS_VISIBLE;
        _ = ShowWindow(h, w.SW_SHOW);
    }
    return h;
}

// A top-level window's ZWIN window (hidden), its outer place and size
// x, y, cx, cy (CW_USEDEFAULT: chosen)
fn topWindow(wn: *Wnd, title: []const u8, x: i32, y: i32, cx: i32, cy: i32) !void {
    const s = scale();
    const style = wn.style;
    const ex = wn.ex;
    var cw = if (cx == w.CW_USEDEFAULT) s.px(480) else cx;
    var ch = if (cy == w.CW_USEDEFAULT or cx == w.CW_USEDEFAULT) s.px(320) else cy;
    // the window's size less its frame; the menu bar is in
    // ZWIN's client area:
    const f = outer(.{}, style, info.dpi, false);
    if (cx != w.CW_USEDEFAULT) cw = @max(1, cw - f.width());
    if (cy != w.CW_USEDEFAULT and cx != w.CW_USEDEFAULT) ch = @max(1, ch - f.height()) else ch += wn.menuHeight();
    var flags: u32 = zwin.Flag.hidden;
    if (!framed(style)) flags |= zwin.Flag.popup;
    if (style & w.WS_THICKFRAME == 0) flags |= zwin.Flag.fixed;
    if (style & w.WS_MINIMIZEBOX == 0) flags |= zwin.Flag.no_minimize;
    if (style & w.WS_MAXIMIZEBOX == 0) flags |= zwin.Flag.no_maximize;
    if (ex & w.WS_EX_TOPMOST != 0) flags |= zwin.Flag.top;
    // on the panel as on Windows' taskbar: not tool windows or owned
    // ones, unless WS_EX_APPWINDOW:
    if (ex & w.WS_EX_APPWINDOW == 0 and (ex & w.WS_EX_TOOLWINDOW != 0 or wn.owner != null)) flags |= zwin.Flag.no_panel;
    if (unaware) flags |= zwin.Flag.unaware;
    const px = if (x == w.CW_USEDEFAULT) -1 else x - f.left;
    const py = if (x == w.CW_USEDEFAULT or y == w.CW_USEDEFAULT) -1 else y - f.top;
    wn.zw = try client.create(title, px, py, cw, ch, flags);
    _ = menus.fitBar(wn);
    // an owned one (a dialog): above its owner, modal while that is
    // disabled (as Windows' modal dialogs and message boxes):
    if (wn.owner) |o| if (o.top().zw) |oz| {
        client.setOwner(&wn.zw.?, oz.id, !o.top().enabled) catch {};
    };
}

fn CreateWindowExW(ex: DWORD, class_p: usize, title: ?[*:0]const u16, style: DWORD, x: i32, y: i32, cx: i32, cy: i32, parent: HWND, menu: HANDLE, inst: HANDLE, param: usize) callconv(cc) HWND {
    var buf: [256]u8 = undefined;
    const t = if (title) |p| w.fromWide(p, -1, &buf) else "";
    return create(ex, class_p, t, style, x, y, cx, cy, parent, menu, inst, param, false);
}

fn CreateWindowExA(ex: DWORD, class_p: usize, title: ?[*:0]const u8, style: DWORD, x: i32, y: i32, cx: i32, cy: i32, parent: HWND, menu: HANDLE, inst: HANDLE, param: usize) callconv(cc) HWND {
    const t = if (title) |p| std.mem.span(p) else "";
    return create(ex, class_p, t, style, x, y, cx, cy, parent, menu, inst, param, true);
}

// Gone from the tables; freed between messages
fn dispose(x: *Wnd) void {
    x.dead = true;
    if (x.rgn != 0) if (gdiTable()) |g| {
        _ = g.DeleteObject(x.rgn);
    };
    const i = (x.hwnd & 0xFFFFF) - 1;
    slots.items[i] = null;
    dead_list.append(a, x) catch {};
}

fn freeDead() void {
    for (dead_list.items) |x| {
        x.update.deinit();
        x.children.deinit(a);
        for (x.props.items) |pr| a.free(pr.name);
        x.props.deinit(a);
        a.free(x.extra);
        a.destroy(x);
    }
    dead_list.clearRetainingCapacity();
}

pub fn DestroyWindow(h: HWND) callconv(cc) BOOL {
    const x = wndOf(h) orelse {
        setError(ERROR_INVALID_WINDOW_HANDLE);
        return 0;
    };
    // hidden first, as Windows' SetWindowPos(SWP_HIDEWINDOW) (no
    // WM_SHOWWINDOW): Tk's toplevels unmap on it
    if (x.visible) {
        var cur = currentRect(x);
        posChanging(x, &cur, w.SWP_NOMOVE | w.SWP_NOSIZE | w.SWP_HIDEWINDOW);
        if (wndOf(h) == null) return 1;
        x.visible = false;
        x.style &= ~w.WS_VISIBLE;
        if (x.zw) |*z| client.show(z, false) catch {};
        posChanged(x, w.SWP_NOMOVE | w.SWP_NOSIZE | w.SWP_HIDEWINDOW);
        if (wndOf(h) == null) return 1;
    }
    if (x.parent) |p| {
        for (p.children.items, 0..) |c, i| if (c == x) {
            _ = p.children.orderedRemove(i);
            break;
        };
        invalidate(p, x.rect, true);
    }
    destroyTree(x);
    return 1;
}

// WM_DESTROY parent first, WM_NCDESTROY children first
fn destroyTree(x: *Wnd) void {
    const h = x.hwnd;
    // windows it owns go first, as on Windows:
    if (x.parent == null) {
        while (true) {
            const o = for (slots.items) |s_| {
                if (s_) |o| if (!o.dead and o.owner == x and o.parent == null) break o;
            } else break;
            destroyTree(o);
        }
    }
    if (x.zw) |*z| client.show(z, false) catch {};
    // the parent told first (WM_PARENTNOTIFY), as Windows:
    if (x.parent) |p| if (x.ex & 0x4 == 0 and !p.dead) {
        _ = send(p, 0x0210, @as(WPARAM, w.WM_DESTROY) | @as(WPARAM, @as(u16, @truncate(@as(usize, @bitCast(x.id))))) << 16, @bitCast(h));
        if (wndOf(h) == null) return;
    };
    _ = send(x, w.WM_DESTROY, 0, 0);
    if (wndOf(h) == null) return;
    while (x.children.items.len > 0) destroyTree(x.children.pop().?);
    _ = send(x, w.WM_NCDESTROY, 0, 0);
    killTimers(h);
    if (focus == x) focus = null;
    if (capture == x) capture = null;
    if (hover == x) hover = null;
    if (active == x) active = null;
    scroll.forget(x);
    if (x.zw) |*z| client.destroy(z);
    // a removed child's top-level window may remember it, a
    // window its owner:
    for (slots.items) |s| if (s) |o| {
        if (o.focus == x) o.focus = null;
        if (o.owner == x) o.owner = null;
    };
    dispose(x);
}

// Into another window, or (0) a window of its own: top-level windows
// docked into others (their ZWIN window gone), children floated out
// (one made), staying where they are on the screen
pub fn SetParent(h: HWND, new_h: HWND) callconv(cc) HWND {
    const x = wndOf(h) orelse return 0;
    // the desktop: none, a top-level window:
    const np: ?*Wnd = if (new_h == 0 or new_h == desktop) null else (wndOf(new_h) orelse return 0);
    const old = x.parent;
    const old_h: HWND = if (old) |o| o.hwnd else 0;
    if (np == old) return old_h;
    // not into itself or its own children:
    var c: ?*Wnd = np;
    while (c) |n| : (c = n.parent) if (n == x) return 0;
    // where it is on the screen (its outer rectangle):
    var sr: Rect = undefined;
    _ = GetWindowRect(h, &sr);
    if (old) |o| {
        invalidate(o, x.rect, true);
        for (o.children.items, 0..) |k, i| if (k == x) {
            _ = o.children.orderedRemove(i);
            break;
        };
    } else if (x.zw) |*z| {
        client.destroy(z);
        x.zw = null;
    }
    if (np) |p| {
        const po = screenOrigin(p);
        x.parent = p;
        x.owner = null;
        x.rect = sr.offset(-po[0], -po[1]);
        p.children.insert(a, 0, x) catch {};
        invalidateTree(x);
    } else {
        x.parent = null;
        topWindow(x, x.title[0..x.title_len], sr.left, sr.top, sr.width(), sr.height()) catch return 0;
        const sz = x.clientSize();
        _ = send(x, w.WM_SIZE, w.SIZE_RESTORED, w.makelparam(sz[0], sz[1]));
        if (x.visible) if (x.zw) |*z| {
            invalidateTree(x);
            client.show(z, true) catch {};
        };
    }
    return old_h;
}

// A message straight to the window procedure
pub fn send(x: *Wnd, msg: UINT, wp: WPARAM, lp: LPARAM) LRESULT {
    return x.proc(x.hwnd, msg, wp, lp);
}

pub fn SendMessageW(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = wndOf(h) orelse return 0;
    return send(x, msg, wp, lp);
}

// To a window of a W class the text messages' strings become
// UTF-16 (and back), as Windows does
pub fn SendMessageA(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = wndOf(h) orelse return 0;
    if (x.ansi) return send(x, msg, wp, lp);
    // (a data only list's or combo box's "strings" are its data):
    const in_text = switch (msg) {
        w.WM_SETTEXT, w.EM_REPLACESEL => true,
        w.LB_ADDSTRING, w.LB_INSERTSTRING, w.LB_FINDSTRING, 0x1A2, 0x18C => !controls.listData(x), // LB_FINDSTRINGEXACT, LB_SELECTSTRING
        w.CB_ADDSTRING, w.CB_INSERTSTRING, w.CB_FINDSTRING, w.CB_FINDSTRINGEXACT, w.CB_SELECTSTRING => !controls.comboData(x),
        else => false,
    };
    if (in_text and lp != 0) {
        var wide: [1024]u16 = undefined;
        _ = w.toWide(std.mem.span(@as([*:0]const u8, @ptrFromInt(@as(usize, @bitCast(lp))))), &wide);
        return send(x, msg, wp, @bitCast(@intFromPtr(&wide)));
    }
    const out_text = switch (msg) {
        w.WM_GETTEXT => true,
        w.LB_GETTEXT => !controls.listData(x),
        w.CB_GETLBTEXT => !controls.comboData(x),
        else => false,
    };
    if (out_text and lp != 0) {
        var wide: [1024]u16 = undefined;
        // WM_GETTEXT's wParam is the room; the others' an index:
        const n = send(x, msg, if (msg == w.WM_GETTEXT) wide.len else wp, @bitCast(@intFromPtr(&wide)));
        if (n < 0) return n;
        var tmp: [1024]u8 = undefined;
        const t = w.fromWide(&wide, @intCast(@min(n, wide.len)), &tmp);
        const out: [*]u8 = @ptrFromInt(@as(usize, @bitCast(lp)));
        const room: usize = if (msg == w.WM_GETTEXT) wp else t.len + 1;
        if (room == 0) return 0;
        const k = @min(t.len, room - 1);
        @memcpy(out[0..k], t[0..k]);
        out[k] = 0;
        return @intCast(k);
    }
    return send(x, msg, wp, lp);
}

fn CallWindowProcW(p: w.WNDPROC, h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    return p(h, msg, wp, lp);
}

fn CallWindowProcA(p: w.WNDPROC, h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    return p(h, msg, wp, lp);
}

pub fn setTitle(x: *Wnd, t: []const u8) void {
    x.title_len = @min(t.len, x.title.len);
    @memcpy(x.title[0..x.title_len], t[0..x.title_len]);
    if (x.zw) |*z| client.setTitle(z, x.title[0..x.title_len]) catch {};
}

const WM_CONTEXTMENU = 0x007B;
pub const WM_SETCURSOR = 0x0020;
const WM_PRINT = 0x0317;
const WM_PRINTCLIENT = 0x0318;
const PRF_CHECKVISIBLE = 0x1;
const PRF_CLIENT = 0x4;
const PRF_ERASEBKGND = 0x8;

// WM_PRINTCLIENT for windows that draw on the screen only (USER's
// and COMCTL's controls): drawn there by their own class procedure,
// then copied into the DC asked for (programs' double buffers)
var printing: ?*Wnd = null;

fn printClient(x: *Wnd, hdc: w.HDC) void {
    if (hdc == 0 or printing == x or !x.shown()) return;
    const own = classProc(x) orelse return;
    printing = x;
    defer printing = null;
    invalidate(x, x.clientRect(), false);
    _ = own(x.hwnd, w.WM_PAINT, 0, 0);
    const src = GetDC(x.hwnd);
    if (src == 0) return;
    defer _ = ReleaseDC(x.hwnd, src);
    const r = x.clientRect();
    // SRCCOPY:
    _ = gdi_t.BitBlt(hdc, 0, 0, r.width(), r.height(), src, 0, 0, 0x00CC0020);
}

fn defProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM, ansi: bool) LRESULT {
    const x = wndOf(h) orelse return 0;
    switch (msg) {
        w.WM_NCCREATE => return 1,
        // WM_MOVE and WM_SIZE from WM_WINDOWPOSCHANGED, as Windows'
        // (a program that keeps it to itself gets neither): a
        // top-level window's client on the screen, a child's place
        w.WM_WINDOWPOSCHANGED => {
            const p: *const w.WINDOWPOS = @ptrFromInt(@as(usize, @bitCast(lp)));
            if (p.flags & w.SWP_NOMOVE == 0) {
                const at: [2]i32 = if (x.zw != null) screenOrigin(x) else .{ x.rect.left, x.rect.top };
                _ = send(x, w.WM_MOVE, 0, w.makelparam(at[0], at[1]));
            }
            if (p.flags & w.SWP_NOSIZE == 0) {
                const sz = x.clientSize();
                _ = send(x, w.WM_SIZE, sizeKind(x), w.makelparam(sz[0], sz[1]));
            }
        },
        // WM_PRINT: the background and client area into wp's DC, as
        // the window's own messages (subclasses draw there themselves):
        WM_PRINT => {
            if (lp & PRF_CHECKVISIBLE != 0 and !x.shown()) return 0;
            if (lp & PRF_ERASEBKGND != 0) _ = send(x, w.WM_ERASEBKGND, wp, 0);
            if (lp & PRF_CLIENT != 0) _ = send(x, WM_PRINTCLIENT, wp, lp);
        },
        WM_PRINTCLIENT => printClient(x, wp),
        // THE CONTEXT MENU, as Windows': a right click let through (its
        // place on the screen), the Menu key or Shift+F10 (-1, -1:
        // from the keyboard); a child's up to its parent:
        w.WM_RBUTTONUP => {
            var pt: w.POINT = .{ .x = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp)))))), .y = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp)) >> 16)))) };
            _ = ClientToScreen(h, &pt);
            const xy: u32 = @as(u32, @as(u16, @bitCast(@as(i16, @truncate(pt.x))))) | @as(u32, @as(u16, @bitCast(@as(i16, @truncate(pt.y))))) << 16;
            _ = send(x, WM_CONTEXTMENU, h, @bitCast(@as(usize, xy)));
        },
        WM_CONTEXTMENU => if (x.parent) |p| {
            if (x.style & w.WS_CHILD != 0) return send(p, WM_CONTEXTMENU, wp, lp);
        },
        w.WM_KEYUP => if (wp == 0x5D) { // VK_APPS
            _ = send(x, WM_CONTEXTMENU, h, -1);
        },
        // Shift+F10:
        w.WM_SYSKEYDOWN => if (wp == 0x79 and GetKeyState(0x10) < 0) {
            _ = send(x, WM_CONTEXTMENU, h, -1);
        },
        w.WM_CLOSE => _ = DestroyWindow(h),
        w.WM_SYSCOMMAND => if (wp & 0xFFF0 == w.SC_CLOSE) {
            _ = send(x, w.WM_CLOSE, 0, 0);
        },
        w.WM_PAINT => {
            var ps: w.PAINTSTRUCT = undefined;
            _ = BeginPaint(h, &ps);
            _ = EndPaint(h, &ps);
        },
        w.WM_ERASEBKGND => {
            if (x.brush == 0) return 0;
            var r = x.clientRect();
            _ = gdi_t.zdos_gdi_fill_rect(wp, &r, x.brush);
            return 1;
        },
        w.WM_NCHITTEST => return w.HTCLIENT,
        // the parent first (it may set its own), then the class cursor
        // of the window under the pointer (wp), as Windows:
        WM_SETCURSOR => {
            const hit = @as(usize, @bitCast(lp)) & 0xFFFF;
            if (x.style & w.WS_CHILD != 0) if (x.parent) |p| {
                if (send(p, WM_SETCURSOR, wp, lp) != 0) return 1;
            };
            if (hit != w.HTCLIENT) {
                _ = SetCursor(1);
                return 1;
            }
            const under = wndOf(wp) orelse x;
            const c = classOf(under) orelse return 0;
            if (c.cursor == 0) return 0;
            _ = SetCursor(c.cursor);
            return 1;
        },
        // the wheel scrolls a window with a bar, else goes up:
        w.WM_MOUSEWHEEL => if (!scroll.wheel(x, wp)) {
            if (x.parent) |p| return send(p, msg, wp, lp);
        },
        w.WM_SETTEXT => {
            if (lp == 0) {
                setTitle(x, "");
            } else if (ansi) {
                setTitle(x, std.mem.span(@as([*:0]const u8, @ptrFromInt(@as(usize, @bitCast(lp))))));
            } else {
                var buf: [256]u8 = undefined;
                setTitle(x, w.fromWide(@ptrFromInt(@as(usize, @bitCast(lp))), -1, &buf));
            }
            if (x.parent != null) invalidate(x, x.clientRect(), true);
            return 1;
        },
        w.WM_GETTEXT => return titleOut(x, wp, lp, ansi),
        w.WM_GETTEXTLENGTH => {
            if (ansi) return @intCast(x.title_len);
            var wide: [257]u16 = undefined;
            return @intCast(w.toWide(x.title[0..x.title_len], &wide));
        },
        w.WM_SETFONT => {
            x.hfont = wp;
            if (lp != 0) invalidate(x, x.clientRect(), true);
        },
        w.WM_GETFONT => return @bitCast(x.hfont),
        w.WM_ACTIVATE => if (w.loword(wp) != w.WA_INACTIVE) {
            const to = if (x.focus) |f| (if (wndOf(f.hwnd) != null) f else x) else x;
            _ = SetFocus(to.hwnd);
        },
        else => {},
    }
    return 0;
}

pub fn DefWindowProcW(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    return defProc(h, msg, wp, lp, false);
}

pub fn DefWindowProcA(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    return defProc(h, msg, wp, lp, true);
}

pub fn ShowWindow(h: HWND, cmd: i32) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    if (x.zw != null) zoom(x, cmd);
    const was = x.visible;
    const on = cmd != w.SW_HIDE;
    if (on == was) return @intFromBool(was);
    _ = send(x, w.WM_SHOWWINDOW, @intFromBool(on), 0);
    if (wndOf(h) == null) return @intFromBool(was);
    const show_flags: UINT = w.SWP_NOMOVE | w.SWP_NOSIZE | @as(UINT, if (on) w.SWP_SHOWWINDOW else w.SWP_HIDEWINDOW);
    var cur = currentRect(x);
    posChanging(x, &cur, show_flags);
    x.visible = on;
    if (on) x.style |= w.WS_VISIBLE else x.style &= ~w.WS_VISIBLE;
    if (on) askLimits(x);
    if (x.zw) |*z| {
        if (on) {
            invalidateTree(x);
            menus.drawBar(x);
        }
        client.show(z, on) catch {};
    } else if (x.parent) |p| {
        if (on) invalidateTree(x) else invalidate(p, x.rect, true);
    }
    posChanged(x, show_flags);
    return @intFromBool(was);
}

// WM_GETMINMAXINFO: a resizable top-level window's limits for the
// user's resizing, to ZWIN (Op.limits); Windows' outer sizes, the
// frame taken off as place() does
fn askLimits(x: *Wnd) void {
    if (x.zw == null) return;
    var mm: w.MINMAXINFO = .{
        .ptMaxSize = .{ .x = info.work.width(), .y = info.work.height() },
        .ptMaxPosition = .{ .x = info.work.left, .y = info.work.top },
        .ptMinTrackSize = .{ .x = GetSystemMetrics(34), .y = GetSystemMetrics(35) },
        .ptMaxTrackSize = .{ .x = GetSystemMetrics(59), .y = GetSystemMetrics(60) },
    };
    const default = mm;
    _ = send(x, w.WM_GETMINMAXINFO, 0, @bitCast(@intFromPtr(&mm)));
    // only a sizing frame's limits to ZWIN:
    if (x.style & w.WS_THICKFRAME == 0) return;
    const zw = &(x.zw orelse return);
    const f = outer(.{}, x.style, zw.dpi, false);
    const fw = f.right - f.left;
    const fh = f.bottom - f.top;
    const min_w = @max(0, mm.ptMinTrackSize.x - fw);
    const min_h = @max(0, mm.ptMinTrackSize.y - fh);
    // the defaults: no limit asked:
    const max_w = if (mm.ptMaxTrackSize.x >= default.ptMaxTrackSize.x) 0 else @max(1, mm.ptMaxTrackSize.x - fw);
    const max_h = if (mm.ptMaxTrackSize.y >= default.ptMaxTrackSize.y) 0 else @max(1, mm.ptMaxTrackSize.y - fh);
    client.setLimits(zw, min_w, min_h, max_w, max_h) catch {};
}

// Maximized: the work area, without a title bar the whole screen;
// restored: its rectangle before; minimized: as ZWIN has it
fn zoom(x: *Wnd, cmd: i32) void {
    switch (cmd) {
        w.SW_SHOWMAXIMIZED => if (x.normal == null and x.zoomed == null) {
            const old = currentRect(x);
            x.normal = old;
            x.style |= w.WS_MAXIMIZE;
            const r = if (framed(x.style)) info.work else Rect.xywh(0, 0, info.width, info.height);
            if (!r.isEmpty()) place(x, r, true, true);
        },
        w.SW_RESTORE, w.SW_SHOWNORMAL => if (x.normal orelse x.zoomed) |r| {
            x.normal = null;
            x.zoomed = null;
            x.style &= ~w.WS_MAXIMIZE;
            place(x, r, true, true);
        },
        w.SW_MINIMIZE, w.SW_SHOWMINIMIZED, w.SW_SHOWMINNOACTIVE => if (x.zw) |z| client.minimizeWindow(z.id) catch {},
        else => {},
    }
}

// Its tree painted now (RDW_UPDATENOW | RDW_ALLCHILDREN) and shown
pub fn UpdateWindow(h: HWND) callconv(cc) BOOL {
    if (wndOf(h) == null) return 0;
    batching += 1;
    // at most as many as there are windows (one that paints itself
    // again and again stops there):
    var n = slots.items.len;
    while (n > 0) : (n -= 1) {
        const t = wndOf(h) orelse break;
        const next = toPaint(t, 0, 0, 0) orelse break;
        _ = paintOne(next);
    }
    batching -= 1;
    if (batching == 0) showPainted();
    return 1;
}

// PAINTING

// The children it covers too, unless it has WS_CLIPCHILDREN (as on
// Windows, the parent paints under them, they paint again after it).
// All: RDW_ALLCHILDREN's; none: RDW_NOCHILDREN's
pub const Kids = enum { auto, all, none };

pub fn invalidate(x: *Wnd, r: Rect, erase: bool) void {
    invalidateIn(x, r, erase, .auto);
}

pub fn invalidateIn(x: *Wnd, r: Rect, erase: bool, kids: Kids) void {
    const cut = r.intersect(x.clientRect());
    if (cut.isEmpty()) return;
    x.update.add(cut) catch {};
    if (erase) x.erase = true;
    if (kids == .none) return;
    const clips = x.style & w.WS_CLIPCHILDREN != 0 and kids == .auto;
    for (x.children.items) |c| {
        if (!c.visible) continue;
        // see-through ones (group boxes) are never clipped:
        if (clips and !controls.paintsThrough(c)) continue;
        const part = cut.intersect(c.rect);
        if (part.isEmpty()) continue;
        if (c.vbar != null or c.hbar != null or c.edge() > 0) c.bars_due = true;
        invalidateIn(c, part.offset(-c.rect.left - c.edge(), -c.rect.top - c.edge()), erase, kids);
    }
}

pub fn invalidateTree(x: *Wnd) void {
    invalidate(x, x.clientRect(), true);
    for (x.children.items) |c| invalidateTree(c);
}

pub fn InvalidateRect(h: HWND, r: ?*const w.RECT, erase: BOOL) callconv(cc) BOOL {
    if (h == 0) {
        for (slots.items) |s| if (s) |x| invalidate(x, x.clientRect(), erase != 0);
        return 1;
    }
    const x = wndOf(h) orelse return 0;
    invalidate(x, if (r) |rr| rr.* else x.clientRect(), erase != 0);
    return 1;
}

fn ValidateRect(h: HWND, r: ?*const w.RECT) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    if (r) |rr| x.update.subtract(rr.*) catch {} else x.update.clear();
    return 1;
}

// The region to paint, as the region given (client coordinates);
// NULLREGION 1, SIMPLEREGION 2, COMPLEXREGION 3
fn GetUpdateRgn(h: HWND, rgn: HANDLE, _: BOOL) callconv(cc) i32 {
    const x = wndOf(h) orelse return 0;
    if (rgn == 0) return 0;
    const parts = x.update.items();
    _ = gdi_t.SetRectRgn(rgn, 0, 0, 0, 0);
    if (parts.len == 0) return 1;
    for (parts) |r| {
        const one = gdi_t.CreateRectRgn(r.left, r.top, r.right, r.bottom);
        if (one == 0) return 0;
        _ = gdi_t.CombineRgn(rgn, rgn, one, 2); // RGN_OR
        _ = gdi_t.DeleteObject(one);
    }
    return if (parts.len == 1) 2 else 3;
}

fn GetUpdateRect(h: HWND, r: ?*w.RECT, _: BOOL) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    if (r) |rr| rr.* = x.update.bounds();
    return @intFromBool(!x.update.isEmpty());
}

// Where x may draw in its top-level picture: its client area cut
// by its parents', less its visible children with WS_CLIPCHILDREN
// (see-through ones kept) and, WS_CLIPSIBLINGS, the siblings on top
// of it or of a parent with the style; as Windows, overlapping
// siblings otherwise paint over each other (top ones first)
fn visible(x: *Wnd, out: *gdi.Region) void {
    const o = x.origin();
    // hidden (or in a hidden window): nothing of it on screen:
    if (!x.shown()) {
        out.set(Rect.xywh(0, 0, 0, 0)) catch {};
        return;
    }
    out.set(x.clientRect().offset(o[0], o[1])) catch return;
    var c: *Wnd = x;
    while (c.parent) |p| : (c = p) {
        const po = p.origin();
        out.intersect(p.clientRect().offset(po[0], po[1]));
        // WS_CLIPSIBLINGS: not under the siblings on top (earlier ones):
        if (c.style & w.WS_CLIPSIBLINGS != 0) {
            const at = std.mem.indexOfScalar(*Wnd, p.children.items, c) orelse continue;
            for (p.children.items[0..at]) |k| {
                if (k.visible) out.subtract(k.rect.offset(po[0], po[1])) catch {};
            }
        }
    }
    if (x.style & w.WS_CLIPCHILDREN != 0) for (x.children.items) |k| {
        if (k.visible and !controls.paintsThrough(k)) out.subtract(k.rect.offset(o[0], o[1])) catch {};
    };
}

const Paint = struct { hdc: HDC, top: *Wnd, bounds: Rect, hwnd: HWND = 0 };
var paints: std.ArrayListUnmanaged(Paint) = .empty;

// SHOWN TOGETHER: what WM_PAINTs draw is kept (the top-level
// window's dirty box) and shown once none is left, so a parent
// painted under its children never shows before they paint again
var batching: u32 = 0;
var batch_since: u64 = 0;

fn shownLater(t: *Wnd, b: Rect) void {
    if (b.isEmpty()) return;
    if (batching == 0) {
        if (t.zw) |*z| client.present(z, b) catch {};
        return;
    }
    if (!pendingShow()) batch_since = zdos.millis();
    t.dirty = t.dirty.hull(b);
}

fn pendingShow() bool {
    for (slots.items) |s| {
        const x = s orelse continue;
        if (!x.dead and !x.dirty.isEmpty()) return true;
    }
    return false;
}

pub fn showPainted() void {
    for (slots.items) |s| {
        const x = s orelse continue;
        if (x.dead or x.dirty.isEmpty()) continue;
        const b = x.dirty;
        x.dirty = .{};
        if (x.zw) |*z| client.present(z, b.intersect(z.surface.bounds())) catch {};
    }
}

// The next window to paint in t's tree: a parent before its
// children, siblings from the top (Windows' order)
fn toPaint(t: *Wnd, h: HWND, lo: UINT, hi: UINT) ?*Wnd {
    if (t.dead or !t.visible) return null;
    // UpdateLayeredWindow's picture: as Windows, no WM_PAINT for it:
    if (t.layered_picture) {
        t.update.clear();
        t.bars_due = false;
        return null;
    }
    if (!t.update.isEmpty() or t.bars_due) {
        const pm: w.MSG = .{ .hwnd = t.hwnd, .message = w.WM_PAINT };
        if (matches(&pm, h, lo, hi)) return t;
    }
    for (t.children.items) |c| if (toPaint(c, h, lo, hi)) |n| return n;
    return null;
}

// A WM_PAINT dispatched: not answered with BeginPaint, validated here
// (as Windows does), else it'd come first again and again and the
// windows after it would never be painted
fn paintOne(x: *Wnd) LRESULT {
    const h = x.hwnd;
    x.begun = false;
    batching += 1;
    defer batching -= 1;
    const r = if (x.update.isEmpty()) 0 else send(x, w.WM_PAINT, 0, 0);
    const still = wndOf(h) orelse return r;
    if (!still.begun) {
        still.update.clear();
        still.erase = false;
    }
    // its bars and frame, when its painting didn't draw them:
    if (still.bars_due) {
        still.bars_due = false;
        nonClient(still);
    }
    return r;
}

// A child's frame and scroll bars (its non-client area)
fn nonClient(x: *Wnd) void {
    drawFrame(x);
    if (x.vbar != null or x.hbar != null) scroll.drawBars(x);
}

// The frame as Windows draws it: WS_BORDER a line, outside it
// WS_EX_CLIENTEDGE sunken twice (shadow over dark shadow, light under
// highlight), WS_EX_STATICEDGE once
fn drawFrame(x: *Wnd) void {
    if (x.edge() == 0) return;
    const p = x.parent orelse return;
    const z = &(x.top().zw orelse return);
    const po = p.origin();
    var r = x.rect.offset(po[0], po[1]);
    var clip = gdi.Region.init(a);
    defer clip.deinit();
    clip.set(r) catch return;
    var c: ?*Wnd = p;
    while (c) |n| : (c = n.parent) {
        const no = n.origin();
        clip.intersect(n.clientRect().offset(no[0], no[1]));
    }
    var cv = gdi.Canvas.init(&z.surface, &clip);
    const e = edgeColors(themeOf(x));
    const one = scale().line(1);
    const whole = r;
    // WS_BORDER: COLOR_WINDOWFRAME's grey in both looks:
    if (x.style & w.WS_CAPTION == w.WS_BORDER) {
        sides(&cv, r, one, 0x646464, 0x646464);
        r = r.inset(one);
    }
    if (x.ex & 0x200 != 0) {
        sides(&cv, r, one, e.shadow, e.highlight);
        sides(&cv, r.inset(one), one, e.dark, e.light);
        r = r.inset(2 * one);
    }
    if (x.ex & 0x20000 != 0) sides(&cv, r, one, e.shadow, e.highlight);
    client.present(z, whole.intersect(z.surface.bounds())) catch {};
}

// Windows' 3D colours (the light look's those of Windows' classic
// edges, the dark one's to match)
pub const Edges = struct { highlight: u32, light: u32, shadow: u32, dark: u32 };

pub fn edgeColors(t: *const Theme) Edges {
    if (t.background & 0xFF > 0x80) return .{ .highlight = 0xFFFFFF, .light = 0xE3E3E3, .shadow = 0xA0A0A0, .dark = 0x696969 };
    return .{ .highlight = 0x4A4946, .light = t.face, .shadow = t.border, .dark = 0x000000 };
}

// A band n wide inside r as DrawEdge's: top and left tl, bottom and
// right br (the top right corner br's, the bottom left tl's)
pub fn sides(cv: *gdi.Canvas, r: Rect, n: i32, tl: u32, br: u32) void {
    if (n <= 0) return;
    cv.fill(.{ .left = r.left, .top = r.top, .right = r.left + n, .bottom = r.bottom }, tl);
    cv.fill(.{ .left = r.left, .top = r.top, .right = r.right - n, .bottom = r.top + n }, tl);
    cv.fill(.{ .left = r.right - n, .top = r.top, .right = r.right, .bottom = r.bottom }, br);
    cv.fill(.{ .left = r.left + n, .top = r.bottom - n, .right = r.right - n, .bottom = r.bottom }, br);
}

// A DC on x cut to region (picture coordinates)
fn dcFor(x: *Wnd, region: *const gdi.Region) HDC {
    const t = x.top();
    const z = t.zw orelse return 0;
    const o = x.origin();
    const setup: w.DcSetup = .{
        .pixels = @intFromPtr(z.surface.pixels),
        .width = z.surface.width,
        .height = z.surface.height,
        .stride = z.surface.stride,
        .ox = o[0],
        .oy = o[1],
        .dpi = z.dpi,
        .clip_count = @intCast(region.items().len),
        .clip = region.items().ptr,
        // a look of its own (a program's dark or light mode): its
        // system colours' brushes so (the class's background ...):
        .look = lookOf(x),
    };
    const hdc = gdi_t.zdos_gdi_begin(&setup);
    if (hdc != 0) paints.append(a, .{ .hdc = hdc, .top = t, .bounds = region.bounds(), .hwnd = x.hwnd }) catch {};
    return hdc;
}

// A GPU texture as the picture of h: only a top-level window that
// is all client area, without visible children
pub fn zdos_user_picture(h: HWND, texture: u32, width: i32, height: i32) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    const z = if (x.zw) |*z| z else return 0;
    if (!x.shown() or !std.meta.eql(x.clientRect().offset(x.origin()[0], x.origin()[1]), z.surface.bounds())) return 0;
    for (x.children.items) |k| if (k.visible) return 0;
    client.presentGpu(z, texture, width, height) catch return 0;
    x.on_gpu = true;
    return 1;
}

// A DC on x with the clip of d (a parent drawing in a control paint)
pub fn drawDc(x: *Wnd, d: *const Draw) HDC {
    return dcFor(x, &d.region);
}

// The DC goes; what it may have drawn is shown. Over a texture only
// if it drew: the memory below has no picture
fn endDc(hdc: HDC) bool {
    for (paints.items, 0..) |p, i| {
        if (p.hdc != hdc) continue;
        _ = paints.swapRemove(i);
        const drawn = gdi_t.zdos_gdi_drawn(hdc) != 0;
        gdi_t.zdos_gdi_end(hdc);
        if (wndOf(p.top.hwnd) == null or p.top.on_gpu and !drawn) return true;
        p.top.on_gpu = false;
        shownLater(p.top, p.bounds);
        return true;
    }
    return false;
}

fn BeginPaint(h: HWND, ps: *w.PAINTSTRUCT) callconv(cc) HDC {
    const x = wndOf(h) orelse return 0;
    // the caret off while the window paints (as Windows):
    caret.painting(h);
    x.bars_due = false;
    nonClient(x);
    var region = gdi.Region.init(a);
    defer region.deinit();
    visible(x, &region);
    const o = x.origin();
    var update = gdi.Region.init(a);
    defer update.deinit();
    update.copyFrom(&x.update) catch {};
    update.offset(o[0], o[1]);
    // the update region within what is visible:
    var cut = gdi.Region.init(a);
    defer cut.deinit();
    for (update.items()) |u| for (region.items()) |v| {
        cut.add(u.intersect(v)) catch {};
    };
    const bounds = x.update.bounds();
    x.update.clear();
    x.begun = true;
    const erase = x.erase;
    x.erase = false;
    const hdc = dcFor(x, &cut);
    ps.* = .{ .hdc = hdc, .fErase = 0, .rcPaint = bounds, .fRestore = 0, .fIncUpdate = 0, .rgbReserved = @splat(0) };
    if (erase and hdc != 0) ps.fErase = @intFromBool(send(x, w.WM_ERASEBKGND, hdc, 0) == 0);
    return hdc;
}

fn EndPaint(_: HWND, ps: *const w.PAINTSTRUCT) callconv(cc) BOOL {
    return @intFromBool(endDc(ps.hdc));
}

pub fn GetDC(h: HWND) callconv(cc) HDC {
    // the screen's: a display DC, for its sizes and the like:
    if (h == 0) return if (ensure()) gdi_t.CreateCompatibleDC(0) else 0;
    const x = wndOf(h) orelse return 0;
    var region = gdi.Region.init(a);
    defer region.deinit();
    visible(x, &region);
    return dcFor(x, &region);
}

pub fn ReleaseDC(h: HWND, hdc: HDC) callconv(cc) i32 {
    if (endDc(hdc)) return 1;
    // GetDC(NULL)'s display DC:
    return if (h == 0) gdi_t.DeleteDC(hdc) else 0;
}

// The window of a DC USER gave (GetDC, BeginPaint ...); 0: another's
fn WindowFromDC(hdc: HDC) callconv(cc) HWND {
    for (paints.items) |p| if (p.hdc == hdc) {
        return if (wndOf(p.hwnd) != null) p.hwnd else 0;
    };
    return 0;
}

// DRAWING THE BUILT-IN CLASSES: with apps/zdos/gdi straight onto
// the top-level window's picture, cut to the update region (all if
// none), then shown

pub const Draw = struct {
    region: gdi.Region,
    canvas: gdi.Canvas,
    ox: i32,
    oy: i32,
    s: gdi.Scale,
    top: *Wnd,

    // A rectangle of the window's client area in the picture
    pub fn r(d: *const Draw, rr: Rect) Rect {
        return rr.offset(d.ox, d.oy);
    }

    pub fn font(d: *const Draw, size: f32, weight: u16) ?*gdi.Font {
        const f = fonts() orelse return null;
        return f.get(.{ .size = size, .weight = weight }, d.s.dpi) catch null;
    }

    pub fn ui(d: *const Draw) ?*gdi.Font {
        return d.font(Win.text_size, theme.text_weight);
    }

    // The window's font (WM_SETFONT's), else the UI's; lfHeight in the
    // window's pixels, as GDI's
    pub fn wndFont(d: *const Draw, x: *const Wnd) ?*gdi.Font {
        _ = d;
        return fontOf(x, theme.text_weight);
    }

    // Text with its baseline at x, y (client coordinates), cut to clip
    pub fn text(d: *Draw, f: *gdi.Font, x: i32, y: i32, t: []const u8, color: u32, clip: ?Rect) void {
        if (clip) |c| {
            var sub = gdi.Region.init(a);
            defer sub.deinit();
            sub.copyFrom(&d.region) catch return;
            sub.intersect(d.r(c));
            var cv = gdi.Canvas.init(d.canvas.surface, &sub);
            f.draw(&cv, x + d.ox, y + d.oy, t, color);
            return;
        }
        f.draw(&d.canvas, x + d.ox, y + d.oy, t, color);
    }
};

// Fonts for the built-in classes: GDI.ZDL's files, FreeType here
var own_fonts: gdi.Fonts = undefined;
var fonts_ready = false;

pub fn fonts() ?*gdi.Fonts {
    if (!ensure()) return null;
    if (!fonts_ready) {
        own_fonts = gdi.Fonts.initBorrowing(a, @ptrFromInt(gdi_t.zdos_gdi_fonts()));
        fonts_ready = true;
    }
    return &own_fonts;
}

// d stays where it is until endDraw (its canvas points into it)
pub fn beginDraw(x: *Wnd, d: *Draw) bool {
    const t = x.top();
    if (t.zw == null) return false;
    d.region = gdi.Region.init(a);
    visible(x, &d.region);
    const o = x.origin();
    if (!x.update.isEmpty()) {
        var update = gdi.Region.init(a);
        defer update.deinit();
        update.copyFrom(&x.update) catch {};
        update.offset(o[0], o[1]);
        var cut = gdi.Region.init(a);
        for (update.items()) |u| for (d.region.items()) |v| {
            cut.add(u.intersect(v)) catch {};
        };
        d.region.deinit();
        d.region = cut;
    }
    x.update.clear();
    x.erase = false;
    x.begun = true;
    d.ox = o[0];
    d.oy = o[1];
    d.s = .{ .dpi = t.zw.?.dpi };
    d.top = t;
    d.canvas = gdi.Canvas.init(&t.zw.?.surface, &d.region);
    return true;
}

pub fn endDraw(d: *Draw) void {
    const b = d.region.bounds();
    d.region.deinit();
    shownLater(d.top, b);
}

// GEOMETRY

// GetDesktopWindow's: the screen, nothing more
pub const desktop: HWND = 0x7FF00001;

fn screenRect() w.RECT {
    _ = ensure();
    return .{ .right = info.width, .bottom = info.height };
}

pub fn GetClientRect(h: HWND, r: *w.RECT) callconv(cc) BOOL {
    if (h == desktop) {
        r.* = screenRect();
        return 1;
    }
    const x = wndOf(h) orelse return 0;
    r.* = x.clientRect();
    return 1;
}

// A window's font: WM_SETFONT's (a dialog's template font, the
// program's), else the UI's at weight (a normal one given: weight too)
pub fn fontOf(x: *const Wnd, weight: u16) ?*gdi.Font {
    return fontOfHandle(x.hfont, weight);
}

// A GDI font (0: the UI's at weight) as drawn here
pub fn fontOfHandle(hfont: HANDLE, weight: u16) ?*gdi.Font {
    const f = fonts() orelse return null;
    const s = scale();
    const ui = f.get(.{ .size = Win.text_size, .weight = weight }, s.dpi) catch null;
    if (hfont == 0) return ui;
    var desc: zdos.gdi_api.FontDesc = undefined;
    if (gdi_t.zdos_gdi_font_desc(hfont, &desc) == 0) return ui;
    const dpi: f32 = @floatFromInt(s.dpi);
    const px: f32 = if (desc.height < 0) @floatFromInt(-desc.height) else if (desc.height > 0) @as(f32, @floatFromInt(desc.height)) / 1.21 else Win.text_size * dpi / 96;
    const w8: u16 = if (desc.weight == 0 or desc.weight == 400) weight else desc.weight;
    return f.get(.{ .size = px * 96 / dpi, .weight = w8, .italic = desc.italic != 0, .mono = desc.mono != 0, .family = desc.family }, s.dpi) catch ui;
}

// A list box's row: the font's height, as Windows' (tmHeight)
pub fn rowHeightOf(x: *const Wnd) i32 {
    const f = fontOf(x, theme.text_weight) orelse return scale().px(15);
    return f.height();
}

// A combo box's field, its frame in: as Windows' 13/8 of the font's
// height (21 for Tahoma 8), at every scale
pub fn fieldHeightOf(x: *const Wnd) i32 {
    const f = fontOf(x, theme.text_weight) orelse return scale().px(21);
    return @divTrunc(13 * f.height(), 8);
}

// x's client area's 0, 0 on the screen
pub fn screenOrigin(x: *Wnd) [2]i32 {
    const t = x.top();
    const o = x.origin();
    const z = t.zw orelse return o;
    return .{ z.x + o[0], z.y + o[1] };
}

pub fn GetWindowRect(h: HWND, r: *w.RECT) callconv(cc) BOOL {
    if (h == desktop) {
        r.* = screenRect();
        return 1;
    }
    const x = wndOf(h) orelse return 0;
    if (x.zw) |z| {
        r.* = outer(Rect.xywh(z.x, z.y, z.surface.width, z.surface.height), x.style, z.dpi, false);
        return 1;
    }
    // a child's: its rectangle (frame, bars) in the screen's:
    const p = x.parent orelse return 0;
    const o = screenOrigin(p);
    r.* = x.rect.offset(o[0], o[1]);
    return 1;
}

pub fn ClientToScreen(h: HWND, p: *w.POINT) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    const o = screenOrigin(x);
    p.x += o[0];
    p.y += o[1];
    return 1;
}

fn ScreenToClient(h: HWND, p: *w.POINT) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    const o = screenOrigin(x);
    p.x -= o[0];
    p.y -= o[1];
    return 1;
}

// To the window rectangle r (a child's: in its parent's client area)
pub fn place(x: *Wnd, asked_: Rect, sized_: bool, moved: bool) void {
    // WM_WINDOWPOSCHANGING first: the program may change the place
    // or size (keep a ratio, snap, a least size), as on Windows
    var asked = asked_;
    posChanging(x, &asked, @as(UINT, if (moved) 0 else w.SWP_NOMOVE) | @as(UINT, if (sized_) 0 else w.SWP_NOSIZE));
    if (sized_) ncCalcSize(x, asked);
    const r = if (x.zw == null) controls.placed(x, asked) else asked;
    // a child's size as placed (a combo box's kept):
    const sized = if (x.zw == null) r.width() != x.rect.width() or r.height() != x.rect.height() else sized_;
    if (x.zw) |*z| {
        const f = outer(.{}, x.style, z.dpi, false);
        const c = Rect{ .left = r.left - f.left, .top = r.top - f.top, .right = r.right - f.right, .bottom = r.bottom - f.bottom };
        client.move(z, c.left, c.top, @max(1, c.width()), @max(1, c.height())) catch return;
        if (sized) {
            _ = menus.fitBar(x);
            invalidateTree(x);
        }
    } else if (x.parent) |p| {
        // where it is already, nothing to paint:
        if (std.meta.eql(x.rect, r)) return;
        invalidate(p, x.rect, true);
        x.rect = r;
        // the parent under its new place too (a see-through one, a
        // group box, shows it):
        if (x.visible) invalidate(p, r, true);
        invalidateTree(x);
    }
    // WM_MOVE, WM_SIZE: from WM_WINDOWPOSCHANGED (defProc's)
    if (moved or sized) posChanged(x, @as(UINT, if (moved) 0 else w.SWP_NOMOVE) | @as(UINT, if (sized) 0 else w.SWP_NOSIZE));
}

// WM_WINDOWPOSCHANGING, before a window moves, changes its size, is
// shown or hidden: r the new window rectangle, as the program leaves
// it (SWP_NOMOVE, SWP_NOSIZE: those parts kept)
pub fn posChanging(x: *Wnd, r: *Rect, flags: UINT) void {
    var p: w.WINDOWPOS = .{
        .hwnd = x.hwnd,
        .x = r.left,
        .y = r.top,
        .cx = r.width(),
        .cy = r.height(),
        .flags = flags | w.SWP_NOZORDER | w.SWP_NOACTIVATE,
    };
    _ = send(x, w.WM_WINDOWPOSCHANGING, 0, @bitCast(@intFromPtr(&p)));
    if (flags & w.SWP_NOMOVE == 0) r.* = r.offset(p.x - r.left, p.y - r.top);
    if (flags & w.SWP_NOSIZE == 0) r.* = Rect.xywh(r.left, r.top, @max(0, p.cx), @max(0, p.cy));
}

// WM_NCCALCSIZE before a new size (wParam TRUE): the new window
// rectangle, the old one and its client (told; ZWIN keeps the frame)
const NCCALCSIZE_PARAMS = extern struct { rgrc: [3]w.RECT, lppos: *w.WINDOWPOS };

fn ncCalcSize(x: *Wnd, new: Rect) void {
    const old = currentRect(x);
    var pos: w.WINDOWPOS = .{ .hwnd = x.hwnd, .x = new.left, .y = new.top, .cx = new.width(), .cy = new.height(), .flags = w.SWP_NOZORDER | w.SWP_NOACTIVATE };
    var params: NCCALCSIZE_PARAMS = .{ .rgrc = .{ new, old, old }, .lppos = &pos };
    _ = send(x, w.WM_NCCALCSIZE, 1, @bitCast(@intFromPtr(&params)));
}

// WM_WINDOWPOSCHANGED, after a window moved, changed its size or was
// shown or hidden; WM_MOVE and WM_SIZE come apart from it (some
// programs only follow this one)
pub fn posChanged(x: *Wnd, flags: UINT) void {
    const r = currentRect(x);
    var p: w.WINDOWPOS = .{
        .hwnd = x.hwnd,
        .x = r.left,
        .y = r.top,
        .cx = r.width(),
        .cy = r.height(),
        .flags = flags | w.SWP_NOZORDER | w.SWP_NOACTIVATE,
    };
    _ = send(x, w.WM_WINDOWPOSCHANGED, 0, @bitCast(@intFromPtr(&p)));
}

// WM_SIZE's wParam: SIZE_MAXIMIZED for a maximized top-level window
pub fn sizeKind(x: *const Wnd) WPARAM {
    if (x.zw != null and (x.normal != null or x.zoomed != null)) return w.SIZE_MAXIMIZED;
    return w.SIZE_RESTORED;
}

pub fn currentRect(x: *Wnd) Rect {
    if (x.zw != null) {
        var r: Rect = undefined;
        _ = GetWindowRect(x.hwnd, &r);
        return r;
    }
    return x.rect;
}

pub fn MoveWindow(h: HWND, x_: i32, y: i32, cx: i32, cy: i32, _: BOOL) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    const old = currentRect(x);
    const r = Rect.xywh(x_, y, cx, cy);
    place(x, r, r.width() != old.width() or r.height() != old.height(), r.left != old.left or r.top != old.top);
    return 1;
}

// A child's place among its siblings (without SWP_NOZORDER): HWND_TOP
// 0 (and the TOPMOST ones), HWND_BOTTOM 1, else just under after
fn restack(x: *Wnd, after: HWND) void {
    const p = x.parent orelse return;
    const k = &p.children;
    const i = std.mem.indexOfScalar(*Wnd, k.items, x) orelse return;
    _ = k.orderedRemove(i);
    const at: usize = switch (after) {
        // HWND_TOP, TOPMOST (-1), NOTOPMOST (-2):
        0, std.math.maxInt(usize), std.math.maxInt(usize) - 1 => 0,
        1 => k.items.len, // HWND_BOTTOM
        else => if (std.mem.indexOfScalar(*Wnd, k.items, wndOf(after) orelse x)) |j| j + 1 else i,
    };
    k.insert(a, @min(at, k.items.len), x) catch k.append(a, x) catch {};
    invalidateTree(x);
}

pub fn SetWindowPos(h: HWND, after: HWND, x_: i32, y: i32, cx: i32, cy: i32, flags: UINT) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    if (flags & w.SWP_NOZORDER == 0) restack(x, after);
    const old = currentRect(x);
    var r = old;
    if (flags & w.SWP_NOMOVE == 0) r = Rect.xywh(x_, y, r.width(), r.height());
    if (flags & w.SWP_NOSIZE == 0) r = Rect.xywh(r.left, r.top, cx, cy);
    if (flags & (w.SWP_NOMOVE | w.SWP_NOSIZE) != (w.SWP_NOMOVE | w.SWP_NOSIZE)) {
        place(x, r, r.width() != old.width() or r.height() != old.height(), r.left != old.left or r.top != old.top);
    }
    // SWP_FRAMECHANGED: a frame style changed, the client area
    // anew, the frame drawn:
    if (flags & 0x0020 != 0) if (x.parent) |p| {
        invalidate(p, x.rect, true);
        invalidateTree(x);
        const sz = x.clientSize();
        _ = send(x, w.WM_SIZE, w.SIZE_RESTORED, w.makelparam(sz[0], sz[1]));
        posChanged(x, w.SWP_NOMOVE | w.SWP_NOSIZE | 0x0020);
    };
    if (flags & w.SWP_SHOWWINDOW != 0) _ = ShowWindow(h, w.SW_SHOW);
    if (flags & w.SWP_HIDEWINDOW != 0) _ = ShowWindow(h, w.SW_HIDE);
    if (flags & w.SWP_NOACTIVATE == 0 and x.zw != null and x.visible) {
        if (x.zw) |*z| client.activate(z) catch {};
    }
    return 1;
}

// DEFERRED: the moves kept, done together at the end
const Deferred = struct { h: HWND, after: HWND, x: i32, y: i32, cx: i32, cy: i32, flags: UINT };
const Defer = struct { moves: std.ArrayListUnmanaged(Deferred) = .empty };

fn BeginDeferWindowPos(n: i32) callconv(cc) HANDLE {
    const d = a.create(Defer) catch return 0;
    d.* = .{};
    d.moves.ensureTotalCapacity(a, @intCast(@max(n, 1))) catch {};
    return @intFromPtr(d);
}

fn DeferWindowPos(hd: HANDLE, h: HWND, after: HWND, x_: i32, y: i32, cx: i32, cy: i32, flags: UINT) callconv(cc) HANDLE {
    if (hd == 0) return 0;
    const d: *Defer = @ptrFromInt(hd);
    d.moves.append(a, .{ .h = h, .after = after, .x = x_, .y = y, .cx = cx, .cy = cy, .flags = flags }) catch return 0;
    return hd;
}

fn EndDeferWindowPos(hd: HANDLE) callconv(cc) BOOL {
    if (hd == 0) return 0;
    const d: *Defer = @ptrFromInt(hd);
    for (d.moves.items) |m| _ = SetWindowPos(m.h, m.after, m.x, m.y, m.cx, m.cy, m.flags);
    d.moves.deinit(a);
    a.destroy(d);
    return 1;
}

// No effects: the window's own state stands for them
fn DrawAnimatedRects(_: HWND, _: i32, _: ?*const w.RECT, _: ?*const w.RECT) callconv(cc) BOOL {
    return 1;
}

// Accessibility's events: no one to tell
fn NotifyWinEvent(_: DWORD, _: HWND, _: i32, _: i32) callconv(cc) void {
    return;
}

fn LockSetForegroundWindow(_: UINT) callconv(cc) BOOL {
    return 1;
}

fn ShowOwnedPopups(_: HWND, _: BOOL) callconv(cc) BOOL {
    return 1;
}

// Whole windows see-through: not here (opaque, as asked or not)
// A dark or light frame (WCA_USEDARKMODECOLORS): as
// DwmSetWindowAttribute's; the other attributes: accepted
const WCA_USEDARKMODECOLORS = 26;
const WINDOWCOMPOSITIONATTRIBDATA = extern struct { Attrib: u32, pvData: ?*const anyopaque, cbData: usize };

fn SetWindowCompositionAttribute(h: HWND, data: ?*anyopaque) callconv(cc) BOOL {
    if (wndOf(h) == null) return 0;
    const d: *align(1) const WINDOWCOMPOSITIONATTRIBDATA = @ptrCast(data orelse return 0);
    if (d.Attrib == WCA_USEDARKMODECOLORS and d.cbData >= 4) if (d.pvData) |v| {
        const dark: *align(1) const u32 = @ptrCast(v);
        _ = zdos_user_dark(h, @as(BOOL, @intFromBool(dark.* != 0)) | 4);
    };
    return 1;
}

fn AdjustWindowRectEx(r: *w.RECT, style: DWORD, menu: BOOL, _: DWORD) callconv(cc) BOOL {
    if (!ensure()) return 0;
    r.* = outer(r.*, style, info.dpi, menu != 0);
    return 1;
}

fn AdjustWindowRect(r: *w.RECT, style: DWORD, menu: BOOL) callconv(cc) BOOL {
    return AdjustWindowRectEx(r, style, menu, 0);
}

// TEXT AND LONGS

// As Windows: WM_SETTEXT and WM_GETTEXT, which the built-in
// classes answer from their own text. A window's text as UTF-8
// travels inside USER.ZDL with lParam's bit 63 / 31 clear and a
// window of a W class gets UTF-16, of an A class UTF-8.
pub fn SetWindowTextW(h: HWND, t: ?[*:0]const u16) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    if (x.ansi) {
        var buf: [1024]u8 = undefined;
        var z: [1025]u8 = undefined;
        const s8 = if (t) |p| w.fromWide(p, -1, &buf) else "";
        @memcpy(z[0..s8.len], s8);
        z[s8.len] = 0;
        return @intCast(send(x, w.WM_SETTEXT, 0, @bitCast(@intFromPtr(&z))));
    }
    return @intCast(send(x, w.WM_SETTEXT, 0, @bitCast(@intFromPtr(t))));
}

pub fn SetWindowTextA(h: HWND, t: ?[*:0]const u8) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    if (!x.ansi) {
        var buf: [1024]u16 = undefined;
        _ = w.toWide(if (t) |p| std.mem.span(p) else "", &buf);
        return @intCast(send(x, w.WM_SETTEXT, 0, @bitCast(@intFromPtr(&buf))));
    }
    return @intCast(send(x, w.WM_SETTEXT, 0, @bitCast(@intFromPtr(t))));
}

// A window's text as UTF-8, through WM_GETTEXT
pub fn textOf(x: *Wnd, out: []u8) []u8 {
    if (x.ansi) {
        const n: usize = @intCast(@max(0, send(x, w.WM_GETTEXT, out.len, @bitCast(@intFromPtr(out.ptr)))));
        return out[0..@min(n, out.len)];
    }
    var wide: [1024]u16 = undefined;
    const n: usize = @intCast(@max(0, send(x, w.WM_GETTEXT, wide.len, @bitCast(@intFromPtr(&wide)))));
    return w.fromWide(&wide, @intCast(@min(n, wide.len)), out);
}

pub fn GetWindowTextW(h: HWND, buf: [*]u16, n: i32) callconv(cc) i32 {
    const x = wndOf(h) orelse return 0;
    if (n <= 0) return 0;
    if (!x.ansi) return @intCast(send(x, w.WM_GETTEXT, @intCast(n), @bitCast(@intFromPtr(buf))));
    var tmp: [1024]u8 = undefined;
    return @intCast(w.toWide(textOf(x, &tmp), buf[0..@intCast(n)]));
}

pub fn GetWindowTextA(h: HWND, buf: [*]u8, n: i32) callconv(cc) i32 {
    const x = wndOf(h) orelse return 0;
    if (n <= 0) return 0;
    if (x.ansi) return @intCast(send(x, w.WM_GETTEXT, @intCast(n), @bitCast(@intFromPtr(buf))));
    var tmp: [1024]u8 = undefined;
    const t = textOf(x, &tmp);
    const k = @min(t.len, @as(usize, @intCast(n)) - 1);
    @memcpy(buf[0..k], t[0..k]);
    buf[k] = 0;
    return @intCast(k);
}

fn GetWindowTextLengthW(h: HWND) callconv(cc) i32 {
    const x = wndOf(h) orelse return 0;
    if (!x.ansi) return @intCast(send(x, w.WM_GETTEXTLENGTH, 0, 0));
    var tmp: [1024]u8 = undefined;
    var wide: [1025]u16 = undefined;
    return @intCast(w.toWide(textOf(x, &tmp), &wide));
}

fn GetWindowTextLengthA(h: HWND) callconv(cc) i32 {
    const x = wndOf(h) orelse return 0;
    var tmp: [1024]u8 = undefined;
    return @intCast(textOf(x, &tmp).len);
}

// The title as the window's class wants it: W UTF-16, A UTF-8
fn titleOut(x: *Wnd, wp: WPARAM, lp: LPARAM, ansi: bool) LRESULT {
    const n: usize = wp;
    if (n == 0 or lp == 0) return 0;
    const t = x.title[0..x.title_len];
    if (ansi) {
        const out: [*]u8 = @ptrFromInt(@as(usize, @bitCast(lp)));
        const k = @min(t.len, n - 1);
        @memcpy(out[0..k], t[0..k]);
        out[k] = 0;
        return @intCast(k);
    }
    const out: [*]u16 = @ptrFromInt(@as(usize, @bitCast(lp)));
    return @intCast(w.toWide(t, out[0..n]));
}

fn getLong(h: HWND, i: i32) isize {
    const x = wndOf(h) orelse return 0;
    return switch (i) {
        w.GWL_STYLE => @as(i32, @bitCast(x.style)),
        w.GWL_EXSTYLE => @as(i32, @bitCast(x.ex)),
        w.GWLP_WNDPROC => @bitCast(@intFromPtr(x.proc)),
        w.GWLP_HINSTANCE => @bitCast(x.instance),
        w.GWLP_HWNDPARENT => if (x.parent) |p| @bitCast(p.hwnd) else 0,
        w.GWLP_USERDATA => x.user,
        w.GWLP_ID => x.id,
        else => blk: {
            if (i < 0 or @as(usize, @intCast(i)) + @sizeOf(isize) > x.extra.len) break :blk 0;
            break :blk std.mem.readInt(isize, x.extra[@intCast(i)..][0..@sizeOf(isize)], .little);
        },
    };
}

// SetWindowLong's style: WM_STYLECHANGING (which may change it), set,
// WM_STYLECHANGED, as Windows
const STYLESTRUCT = extern struct { styleOld: u32, styleNew: u32 };

fn setStyle(x: *Wnd, i: i32, v: u32) void {
    const slot = if (i == w.GWL_STYLE) &x.style else &x.ex;
    var ss: STYLESTRUCT = .{ .styleOld = slot.*, .styleNew = v };
    const which: WPARAM = @bitCast(@as(isize, i));
    _ = send(x, 0x007C, which, @bitCast(@intFromPtr(&ss)));
    slot.* = ss.styleNew;
    if (i == w.GWL_EXSTYLE) layered.exChanged(x, ss.styleOld);
    _ = send(x, 0x007D, which, @bitCast(@intFromPtr(&ss)));
}

fn setLong(h: HWND, i: i32, v: isize) isize {
    const x = wndOf(h) orelse return 0;
    const old = getLong(h, i);
    switch (i) {
        w.GWL_STYLE, w.GWL_EXSTYLE => setStyle(x, i, @truncate(@as(usize, @bitCast(v)))),
        w.GWLP_WNDPROC => if (v != 0) {
            x.proc = @ptrFromInt(@as(usize, @bitCast(v)));
        },
        w.GWLP_USERDATA => x.user = v,
        w.GWLP_ID => x.id = v,
        else => {
            if (i < 0 or @as(usize, @intCast(i)) + @sizeOf(isize) > x.extra.len) return 0;
            std.mem.writeInt(isize, x.extra[@intCast(i)..][0..@sizeOf(isize)], v, .little);
        },
    }
    return old;
}

// The 32-bit ones: extra bytes as 32-bit values
fn getLong32(h: HWND, i: i32) i32 {
    const x = wndOf(h) orelse return 0;
    if (i >= 0) {
        if (@as(usize, @intCast(i)) + 4 > x.extra.len) return 0;
        return std.mem.readInt(i32, x.extra[@intCast(i)..][0..4], .little);
    }
    return @truncate(getLong(h, i));
}

fn setLong32(h: HWND, i: i32, v: i32) i32 {
    const x = wndOf(h) orelse return 0;
    if (i >= 0) {
        if (@as(usize, @intCast(i)) + 4 > x.extra.len) return 0;
        const old = std.mem.readInt(i32, x.extra[@intCast(i)..][0..4], .little);
        std.mem.writeInt(i32, x.extra[@intCast(i)..][0..4], v, .little);
        return old;
    }
    return @truncate(setLong(h, i, v));
}

fn GetWindowLongPtrW(h: HWND, i: i32) callconv(cc) isize {
    return getLong(h, i);
}

fn SetWindowLongPtrW(h: HWND, i: i32, v: isize) callconv(cc) isize {
    return setLong(h, i, v);
}

fn GetWindowLongPtrA(h: HWND, i: i32) callconv(cc) isize {
    return getLong(h, i);
}

fn SetWindowLongPtrA(h: HWND, i: i32, v: isize) callconv(cc) isize {
    return setLong(h, i, v);
}

fn GetWindowLongW(h: HWND, i: i32) callconv(cc) i32 {
    return getLong32(h, i);
}

fn SetWindowLongW(h: HWND, i: i32, v: i32) callconv(cc) i32 {
    return setLong32(h, i, v);
}

fn GetWindowLongA(h: HWND, i: i32) callconv(cc) i32 {
    return getLong32(h, i);
}

fn SetWindowLongA(h: HWND, i: i32, v: i32) callconv(cc) i32 {
    return setLong32(h, i, v);
}

// TIMERS

const Timer = struct { hwnd: HWND, id: usize, ms: u32, due: u64, proc: ?w.TIMERPROC };
var timers: std.ArrayListUnmanaged(Timer) = .empty;
var next_timer: usize = 0x7000;

pub fn SetTimer(h: HWND, id: usize, ms: UINT, p: ?w.TIMERPROC) callconv(cc) usize {
    if (h != 0 and wndOf(h) == null) return 0;
    const tid = if (h == 0) blk: {
        next_timer += 1;
        break :blk next_timer;
    } else id;
    const interval = @max(ms, 10);
    for (timers.items) |*t| {
        if (t.hwnd == h and t.id == tid) {
            t.* = .{ .hwnd = h, .id = tid, .ms = interval, .due = zdos.millis() + interval, .proc = p };
            return tid; // the timer's id, as Windows (programs kill it by that)
        }
    }
    timers.append(a, .{ .hwnd = h, .id = tid, .ms = interval, .due = zdos.millis() + interval, .proc = p }) catch return 0;
    return tid;
}

pub fn KillTimer(h: HWND, id: usize) callconv(cc) BOOL {
    for (timers.items, 0..) |t, i| {
        if (t.hwnd == h and t.id == id) {
            _ = timers.swapRemove(i);
            return 1;
        }
    }
    return 0;
}

fn killTimers(h: HWND) void {
    var i: usize = 0;
    while (i < timers.items.len) {
        if (timers.items[i].hwnd == h) _ = timers.swapRemove(i) else i += 1;
    }
}

// THE QUEUE: messages posted and those made from ZWIN's events;
// then WM_PAINT for a window needing it, then WM_TIMER

var queue: std.ArrayListUnmanaged(w.MSG) = .empty;
var quit: ?i32 = null;
var chars: [64]u21 = undefined; // typed, for TranslateMessage
var char_count: usize = 0;
pub var keys_down: [256]bool = @splat(false);
pub var toggled: [256]bool = @splat(false);
pub var buttons: u32 = 0;
// The last message taken: where the pointer was,
// when (GetMessagePos, GetMessageTime)
pub var last_pt: w.POINT = .{};
pub var last_time: u32 = 0;
var last_down: struct { hwnd: HWND = 0, msg: UINT = 0, at: u64 = 0, x: i32 = 0, y: i32 = 0 } = .{};
pub var pointer: w.POINT = .{}; // on the screen, by the last event

// On the screen now; over the active window in its units:
pub fn pointerNow() w.POINT {
    const p = client.pointer();
    const z = (if (active) |x| x.top().zw else null) orelse return .{ .x = p[0], .y = p[1] };
    const dpi: i32 = if (unaware and screen_dpi > 96) @intCast(screen_dpi) else 96;
    return .{ .x = z.x + @divFloor((p[0] - z.x) * 96, dpi), .y = z.y + @divFloor((p[1] - z.y) * 96, dpi) };
}

// The queue among the program's threads (PostMessage from a worker
// thread): the kernel's mutex (its holder inherits priority)
var queue_mutex: ?zdos.system.Mutex = null;

fn lockQueue() void {
    if (queue_mutex) |m| m.lock() catch {};
}

fn unlockQueue() void {
    if (queue_mutex) |m| m.unlock() catch {};
}

// Queued; the thread waiting in GetMessage woken, as Windows wakes
// the window's thread for a post from another
pub fn post(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) void {
    lockQueue();
    queue.append(a, .{ .hwnd = h, .message = msg, .wParam = wp, .lParam = lp, .time = @truncate(zdos.millis()), .pt = pointer }) catch {};
    unlockQueue();
    if (ready) client.poke();
}

pub fn PostMessageW(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) BOOL {
    if (h != 0 and wndOf(h) == null) return 0;
    post(h, msg, wp, lp);
    return 1;
}

fn PostMessageA(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) BOOL {
    return PostMessageW(h, msg, wp, lp);
}

pub fn PostQuitMessage(code: i32) callconv(cc) void {
    quit = code;
}

fn mkFlags() WPARAM {
    var f: WPARAM = 0;
    if (buttons & 1 != 0) f |= w.MK_LBUTTON;
    if (buttons & 2 != 0) f |= w.MK_RBUTTON;
    if (buttons & 4 != 0) f |= w.MK_MBUTTON;
    if (keys_down[0x10]) f |= w.MK_SHIFT;
    if (keys_down[0x11]) f |= w.MK_CONTROL;
    return f;
}

// The deepest visible, enabled child at x, y of t's client area;
// the point in its own
pub fn childAt(t: *Wnd, x: i32, y: i32) struct { wnd: *Wnd, x: i32, y: i32 } {
    var cur = t;
    var cx = x;
    var cy = y;
    outer_loop: while (true) {
        for (cur.children.items) |c| {
            if (!c.visible or !c.enabled or !c.rect.contains(cx, cy)) continue;
            // group boxes, statics (no SS_NOTIFY): the mouse goes through
            // them (Windows' HTTRANSPARENT), not their children (a dock
            // panel's dialog in a static):
            if (controls.mouseThrough(c)) {
                const inner = childAt(c, cx - c.rect.left - c.edge(), cy - c.rect.top - c.edge());
                if (inner.wnd == c) continue;
                return inner;
            }
            cx -= c.rect.left + c.edge();
            cy -= c.rect.top + c.edge();
            cur = c;
            continue :outer_loop;
        }
        break;
    }
    return .{ .wnd = cur, .x = cx, .y = cy };
}

fn mouseMsg(button: u32, down: bool) UINT {
    return switch (button) {
        2 => if (down) w.WM_RBUTTONDOWN else w.WM_RBUTTONUP,
        4 => if (down) w.WM_MBUTTONDOWN else w.WM_MBUTTONUP,
        else => if (down) w.WM_LBUTTONDOWN else w.WM_LBUTTONUP,
    };
}

fn leave(x: *Wnd) void {
    if (!x.track_leave) return;
    x.track_leave = false;
    post(x.hwnd, w.WM_MOUSELEAVE, 0, 0);
}

// Key state for GetKeyState as a key goes down or up: whether it
// was down
fn keyState(code: u32, down: bool) bool {
    const vk = w.virtualKey(@truncate(code));
    if (vk == 0) return false;
    const was = keys_down[vk];
    keys_down[vk] = down;
    if (down and !was) toggled[vk] = !toggled[vk];
    return was;
}

fn keyLparam(code: u32, down: bool, was: bool) LPARAM {
    var v: u32 = 1 | (code & 0xFF) << 16;
    if (code >= 0xE000) v |= 1 << 24;
    if (keys_down[0x12]) v |= 1 << 29;
    if (was) v |= 1 << 30;
    if (!down) v |= 1 << 31;
    return @as(i32, @bitCast(v));
}

fn pump() void {
    if (!ready) return;
    while (client.nextEvent()) |e| event(e);
}

pub fn event(e: zwin.Event) void {
    const K = zwin.EventKind;
    if (dragEvent(e)) return;
    const t = byZwin(e.window) orelse return;
    const z = t.zw.?;
    // a window disabled by a modal one: a click brings that forward:
    if (!t.enabled) switch (e.kind) {
        K.button_down => {
            if (ownedEnabled(t)) |d| if (d.zw) |*dz| client.activate(dz) catch {};
            return;
        },
        // its keys' state kept (Ctrl let go after a Ctrl+O that opened
        // a modal dialog):
        K.key_down, K.key_up => {
            _ = keyState(e.a, e.kind == K.key_down);
            return;
        },
        K.mouse_move, K.button_up, K.wheel, K.char, K.close => return,
        else => {},
    };
    switch (e.kind) {
        K.mouse_move, K.button_down, K.button_up => {
            pointer = .{ .x = z.x + e.x, .y = z.y + e.y };
            if (e.kind == K.button_down and cues) {
                cues = false;
                if (focus) |f| invalidate(f, f.clientRect(), false);
            }
            const mh = t.menuHeight();
            if (capture == null and e.y < mh) {
                if (hover) |old| leave(old);
                hover = null;
                if (e.kind == K.mouse_move) _ = SetCursor(1);
                menus.barMouse(t, e);
                return;
            }
            menus.barLeave(t);
            if (scroll.dragging()) {
                _ = scroll.mouse(t, e.kind, e.x, e.y, e.a);
                return;
            }
            var target = childAt(t, e.x, e.y - mh);
            if (capture == null and (target.wnd.vbar != null or target.wnd.hbar != null)) {
                if (scroll.mouse(target.wnd, e.kind, e.x, e.y, e.a)) return;
            }
            if (capture) |c| if (c.top() == t) {
                const o = c.origin();
                target = .{ .wnd = c, .x = e.x - o[0], .y = e.y - o[1] };
            };
            const h = target.wnd.hwnd;
            const lp = w.makelparam(target.x, target.y);
            if (e.kind == K.mouse_move) {
                if (hover != target.wnd) {
                    if (hover) |old| leave(old);
                    hover = target.wnd;
                }
                // the pointer's shape: asked of the window (not while
                // the mouse is captured):
                if (capture == null) {
                    const sz = target.wnd.clientSize();
                    const in = target.x >= 0 and target.y >= 0 and target.x < sz[0] and target.y < sz[1];
                    // HTVSCROLL: a bar:
                    const hit: usize = if (in) w.HTCLIENT else 7;
                    _ = send(target.wnd, WM_SETCURSOR, h, @bitCast(hit | @as(usize, w.WM_MOUSEMOVE) << 16));
                }
                post(h, w.WM_MOUSEMOVE, mkFlags(), lp);
                return;
            }
            const down = e.kind == K.button_down;
            if (down) buttons |= e.a else buttons &= ~e.a;
            var msg = mouseMsg(e.a, down);
            if (down) {
                const now = zdos.millis();
                const near = @abs(e.x - last_down.x) <= 4 and @abs(e.y - last_down.y) <= 4;
                if (target.wnd.class_style & w.CS_DBLCLKS != 0 and last_down.hwnd == h and last_down.msg == msg and now - last_down.at < 500 and near) {
                    msg += 2; // the DBLCLK one
                    last_down = .{};
                } else last_down = .{ .hwnd = h, .msg = msg, .at = now, .x = e.x, .y = e.y };
            }
            post(h, msg, mkFlags(), lp);
        },
        K.wheel => {
            // the window under the pointer, as Windows 10:
            const to = childAt(t, e.x, e.y - t.menuHeight()).wnd;
            const delta: i32 = @as(i32, @bitCast(e.a)) * 120;
            const wp: WPARAM = @as(usize, @as(u16, @bitCast(@as(i16, @truncate(delta))))) << 16 | mkFlags();
            post(to.hwnd, w.WM_MOUSEWHEEL, wp, w.makelparam(z.x + e.x, z.y + e.y));
        },
        K.mouse_leave => if (hover) |x| {
            leave(x);
            hover = null;
        },
        K.key_down, K.key_up => {
            input.sinkKey(e.a, e.kind == K.key_down);
            const vk = w.virtualKey(@truncate(e.a));
            if (vk == 0) return;
            const down = e.kind == K.key_down;
            const was = keyState(e.a, down);
            // to the focus if it is in this window, else to the window's
            // own last focus or the window (another window's focus gets
            // none of its keys):
            const mine = if (focus) |f| (if (f.top() == t) f else null) else null;
            const kept = if (t.focus) |f| (if (wndOf(f.hwnd) != null and f.top() == t) f else null) else null;
            const to = mine orelse kept orelse t;
            const sys = keys_down[0x12] and !keys_down[0x11];
            const msg: UINT = if (down) (if (sys) w.WM_SYSKEYDOWN else w.WM_KEYDOWN) else (if (sys) w.WM_SYSKEYUP else w.WM_KEYUP);
            input.rawKey(e.a, down, vk, msg, to.hwnd);
            post(to.hwnd, msg, vk, keyLparam(e.a, down, was));
        },
        K.raw_mouse => {
            input.sinkMouse(e);
            const to = if (focus) |f| (if (f.top() == t) f else t) else t;
            input.rawMouse(e, to.hwnd);
        },
        K.char => {
            if (char_count == chars.len) {
                std.mem.copyForwards(u21, chars[0 .. chars.len - 1], chars[1..]);
                char_count -= 1;
            }
            chars[char_count] = @intCast(e.a);
            char_count += 1;
        },
        K.size => {
            const before = currentRect(t);
            var zz = z;
            client.refresh(&zz) catch return;
            t.zw = zz;
            _ = menus.fitBar(t);
            if (e.a & 1 == 0) t.zoomed = null else if (t.zoomed == null) t.zoomed = before;
            if (t.zoomed != null or t.normal != null) t.style |= w.WS_MAXIMIZE else t.style &= ~w.WS_MAXIMIZE;
            invalidateTree(t);
            menus.drawBar(t);
            posChanged(t, w.SWP_NOMOVE); // WM_SIZE with it
            // limits that depend on the size, asked again:
            askLimits(t);
        },
        K.moved => {
            t.zw.?.x = e.x;
            t.zw.?.y = e.y;
            posChanged(t, w.SWP_NOSIZE); // WM_MOVE with it
        },
        K.close => post(t.hwnd, w.WM_SYSCOMMAND, w.SC_CLOSE, 0),
        K.settings => settingsChanged(e.a != 0, e.b),
        K.activate => {
            if (e.a != 0) {
                active = t;
                post(t.hwnd, w.WM_NCACTIVATE, 1, 0);
                post(t.hwnd, w.WM_ACTIVATE, w.WA_ACTIVE, 0);
            } else {
                if (active == t) active = null;
                if (focus) |f| if (f.top() == t) {
                    t.focus = f;
                    focus = null;
                    _ = send(f, w.WM_KILLFOCUS, 0, 0);
                };
                post(t.hwnd, w.WM_NCACTIVATE, 0, 0);
                post(t.hwnd, w.WM_ACTIVATE, w.WA_INACTIVE, 0);
            }
        },
        else => {},
    }
}

// A theme or scale of ZWIN's (EXPLORER's settings):
// everything painted again; a new DPI as WM_DPICHANGED (sizes
// kept in pixels by ZWIN, the program lays out again)
var dpi_rect: w.RECT = .{};

fn settingsChanged(light: bool, dpi: u32) void {
    const was = info.dpi;
    const old = info;
    applyTheme(light);
    info = client.info() catch info;
    const resized = info.width != old.width or info.height != old.height;
    const size = @as(usize, @intCast(info.height)) << 16 | @as(usize, @intCast(info.width));
    // the program's own cursor at the new scale:
    if (dpi != screen_dpi) {
        screen_dpi = dpi;
        picture_now = 0;
    }
    if (unaware) info.dpi = 96;
    tellScreen();
    pointerChanged();
    for (slots.items) |s_| {
        const x = s_ orelse continue;
        if (x.dead) continue;
        if (x.zw) |*z| {
            client.refresh(z) catch {};
            _ = menus.fitBar(x);
            menus.drawBar(x);
        }
        invalidateTree(x);
        if (x.parent != null) continue;
        if (resized) post(x.hwnd, 0x007E, 32, @bitCast(size)); // WM_DISPLAYCHANGE
        // WM_SETTINGCHANGE, "ImmersiveColorSet":
        post(x.hwnd, 0x001A, 0, @bitCast(@intFromPtr(&immersive)));
        post(x.hwnd, 0x031A, 0, 0); // WM_THEMECHANGED
        if (dpi != was and !unaware) {
            _ = GetWindowRect(x.hwnd, &dpi_rect);
            post(x.hwnd, w.WM_DPICHANGED, @as(usize, dpi) << 16 | dpi, @bitCast(@intFromPtr(&dpi_rect)));
        }
    }
}

// SetSysColors': every window painted again, the top-level ones told
pub fn sysColorsChanged() void {
    for (slots.items) |s_| {
        const x = s_ orelse continue;
        if (x.dead) continue;
        invalidateTree(x);
        if (x.parent == null) post(x.hwnd, 0x0015, 0, 0); // WM_SYSCOLORCHANGE
    }
}

// The enabled top-level window x owns (its modal dialog)
pub fn ownedEnabled(x: *Wnd) ?*Wnd {
    for (slots.items) |s_| {
        const o = s_ orelse continue;
        if (o.dead or o.owner != x or o.parent != null) continue;
        if (o.enabled) return o;
        if (ownedEnabled(o)) |d| return d;
    }
    return null;
}

// h 0: any; else h or its children
fn matches(m: *const w.MSG, h: HWND, lo: UINT, hi: UINT) bool {
    if (lo != 0 or hi != 0) {
        if (m.message < lo or m.message > hi) return false;
    }
    if (h == 0 or m.hwnd == h) return true;
    return IsChild(h, m.hwnd) != 0;
}

fn nextTimer() ?u64 {
    var due: ?u64 = null;
    for (timers.items) |t| due = if (due) |d| @min(d, t.due) else t.due;
    return due;
}

// The next message, removed or not; null: none now
fn take(m: *w.MSG, h: HWND, lo: UINT, hi: UINT, remove: bool) ?bool {
    const r = takeAny(m, h, lo, hi, remove);
    if (r != null and remove) {
        last_pt = m.pt;
        last_time = m.time;
        // a client area's mouse message: its buttons (MK_ flags):
        if (m.message >= w.WM_MOUSEMOVE and m.message <= 0x020E) msg_buttons = @truncate(m.wParam & 0x13);
    }
    return r;
}

// The mouse buttons as of the last mouse message taken (MK_LBUTTON 1,
// MK_RBUTTON 2, MK_MBUTTON 0x10): GetKeyState's, as on Windows
var msg_buttons: u8 = 0;

fn takeAny(m: *w.MSG, h: HWND, lo: UINT, hi: UINT, remove: bool) ?bool {
    freeDead();
    pump();
    // painted a while ago, messages still coming: shown now:
    if (batching == 0 and zdos.millis() -| batch_since > 50) showPainted();
    lockQueue();
    for (queue.items, 0..) |q, i| {
        if (!matches(&q, h, lo, hi)) continue;
        m.* = q;
        if (remove) _ = queue.orderedRemove(i);
        unlockQueue();
        return true;
    }
    unlockQueue();
    if (quit) |code| {
        if (batching == 0) showPainted();
        m.* = .{ .message = w.WM_QUIT, .wParam = @bitCast(@as(isize, code)), .time = @truncate(zdos.millis()) };
        if (remove) quit = null;
        return false;
    }
    for (slots.items) |s| {
        const t = s orelse continue;
        if (t.parent != null) continue;
        const x = toPaint(t, h, lo, hi) orelse continue;
        m.* = .{ .hwnd = x.hwnd, .message = w.WM_PAINT, .time = @truncate(zdos.millis()), .pt = pointer };
        return true;
    }
    // nothing left to paint, so what was painted is shown:
    if (batching == 0) showPainted();
    const now = zdos.millis();
    for (timers.items) |*t| {
        if (t.due > now) continue;
        const tm: w.MSG = .{ .hwnd = t.hwnd, .message = w.WM_TIMER, .wParam = t.id, .lParam = if (t.proc) |p| @bitCast(@intFromPtr(p)) else 0, .time = @truncate(now), .pt = pointer };
        if (!matches(&tm, h, lo, hi)) continue;
        m.* = tm;
        if (remove) t.due = now + t.ms;
        return true;
    }
    return null;
}

// Until something may be there (an event, a timer due)
pub fn wait() bool {
    if (!ready) return false;
    showPainted();
    const due = nextTimer();
    const ms: ?u32 = if (due) |d| @intCast(@min(d -| zdos.millis(), 60_000)) else null;
    _ = client.waitAny(ms) catch return false;
    return true;
}

pub fn GetMessageW(m: *w.MSG, h: HWND, lo: UINT, hi: UINT) callconv(cc) BOOL {
    while (true) {
        if (take(m, h, lo, hi, true)) |more| return @intFromBool(more);
        if (!wait()) {
            // ZWIN gone: as WM_QUIT:
            m.* = .{ .message = w.WM_QUIT };
            return 0;
        }
    }
}

fn GetMessageA(m: *w.MSG, h: HWND, lo: UINT, hi: UINT) callconv(cc) BOOL {
    return GetMessageW(m, h, lo, hi);
}

fn PeekMessageW(m: *w.MSG, h: HWND, lo: UINT, hi: UINT, flags: UINT) callconv(cc) BOOL {
    _ = take(m, h, lo, hi, flags & w.PM_REMOVE != 0) orelse return 0;
    return 1;
}

fn PeekMessageA(m: *w.MSG, h: HWND, lo: UINT, hi: UINT, flags: UINT) callconv(cc) BOOL {
    return PeekMessageW(m, h, lo, hi, flags);
}

// Until one of the handles is signalled (all of them: wait_all) or a
// message of the kinds asked for (the wake mask's QS_*) is there:
// WAIT_OBJECT_0 + i, + n for a message; one sleep for the handles
// and ZWIN's events (KERNEL's zdos_wait_with).
// QS_SENDMESSAGE alone: none (SendMessage calls the window at once
// here, from any thread: never queued)
var kernel_t: ?*const zdos.kernel_api.Api = null;

fn MsgWaitForMultipleObjectsEx(n: DWORD, handles: ?[*]const HANDLE, ms: DWORD, mask: DWORD, flags: DWORD) callconv(cc) DWORD {
    const wait_all = flags & 0x1 != 0; // MWMO_WAITALL
    const queued = mask & ~@as(DWORD, 0x40) != 0; // anything but QS_SENDMESSAGE
    if (n > 0 and kernel_t == null) kernel_t = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return 0xFFFFFFFF;
    const start = zdos.millis();
    if (batching == 0) showPainted();
    while (true) {
        pump();
        if (queued and queue.items.len > 0 and !(wait_all and n > 0)) return n;
        if (n > 0) {
            const r = kernel_t.?.WaitForMultipleObjects(n, handles.?, @intFromBool(wait_all), 0);
            if (r != 0x102) return r; // WAIT_TIMEOUT
        }
        const spent: u64 = zdos.millis() -| start;
        if (ms != 0xFFFFFFFF and spent >= ms) return 0x102;
        const left: u32 = if (ms == 0xFFFFFFFF) 60_000 else @intCast(ms - spent);
        if (!ready) {
            zdos.sleep(@min(left, 10));
            continue;
        }
        if (n == 0) {
            _ = client.waitAny(left) catch return 0xFFFFFFFF;
            continue;
        }
        // the handles and ZWIN's events (and its end) in one sleep:
        // n back when an event came:
        const seq = @atomicLoad(u32, client.eventWord(), .acquire);
        if (client.pending()) continue;
        const wait_ms: DWORD = if (ms == 0xFFFFFFFF) 0xFFFFFFFF else left;
        const r = kernel_t.?.zdos_wait_with(n, handles.?, @intFromBool(wait_all), wait_ms, client.eventWord(), seq, client.serverTask());
        // WAIT_TIMEOUT, an event: looked at again:
        if (r != 0x102 and r != n) return r;
    }
}

fn MsgWaitForMultipleObjects(n: DWORD, handles: ?[*]const HANDLE, _: BOOL, ms: DWORD, mask: DWORD) callconv(cc) DWORD {
    return MsgWaitForMultipleObjectsEx(n, handles, ms, mask, 0);
}

fn WaitMessage() callconv(cc) BOOL {
    pump();
    if (queue.items.len > 0) return 1;
    return @intFromBool(wait());
}

// Characters typed go after the key as WM_CHAR: UTF-16 units, or
// UTF-8 bytes for a window of an ANSI class
pub fn TranslateMessage(m: *const w.MSG) callconv(cc) BOOL {
    if (m.message != w.WM_KEYDOWN and m.message != w.WM_SYSKEYDOWN) return 0;
    pump();
    if (char_count == 0) return 0;
    const x = wndOf(m.hwnd);
    const ansi = if (x) |o| o.ansi else false;
    const msg: UINT = if (m.message == w.WM_SYSKEYDOWN) w.WM_SYSCHAR else w.WM_CHAR;
    for (chars[0..char_count]) |cp| {
        if (ansi) {
            var buf: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(cp, &buf) catch continue;
            for (buf[0..n]) |b| post(m.hwnd, msg, b, 1);
        } else if (cp >= 0x10000) {
            const v = cp - 0x10000;
            post(m.hwnd, msg, 0xD800 + (v >> 10), 1);
            post(m.hwnd, msg, 0xDC00 + (v & 0x3FF), 1);
        } else post(m.hwnd, msg, cp, 1);
    }
    char_count = 0;
    return 1;
}

pub fn DispatchMessageW(m: *const w.MSG) callconv(cc) LRESULT {
    if (m.message == w.WM_TIMER and m.wParam == caret.timer_id and caret.owns(m.hwnd)) {
        caret.blink();
        return 0;
    }
    if (m.message == w.WM_TIMER and m.lParam != 0) {
        const p: w.TIMERPROC = @ptrFromInt(@as(usize, @bitCast(m.lParam)));
        p(m.hwnd, w.WM_TIMER, m.wParam, m.time);
        return 0;
    }
    const x = wndOf(m.hwnd) orelse return 0;
    if (m.message != w.WM_PAINT) return send(x, m.message, m.wParam, m.lParam);
    return paintOne(x);
}

fn DispatchMessageA(m: *const w.MSG) callconv(cc) LRESULT {
    return DispatchMessageW(m);
}

// FOCUS, ACTIVATION, CAPTURE

pub fn SetFocus(h: HWND) callconv(cc) HWND {
    const old = focus;
    const old_h: HWND = if (old) |o| o.hwnd else 0;
    if (h == 0) {
        focus = null;
        if (old) |o| _ = send(o, w.WM_KILLFOCUS, 0, 0);
        return old_h;
    }
    const x = wndOf(h) orelse return 0;
    if (old == x) return old_h;
    if (old) |o| _ = send(o, w.WM_KILLFOCUS, h, 0);
    focus = x;
    x.top().focus = x;
    _ = send(x, w.WM_SETFOCUS, old_h, 0);
    return old_h;
}

pub fn GetFocus() callconv(cc) HWND {
    return if (focus) |f| f.hwnd else 0;
}

pub fn GetActiveWindow() callconv(cc) HWND {
    return if (active) |x| x.hwnd else 0;
}

fn SetActiveWindow(h: HWND) callconv(cc) HWND {
    const old = GetActiveWindow();
    const x = wndOf(h) orelse return 0;
    if (x.top().zw) |*z| client.activate(z) catch {};
    return old;
}

fn SetForegroundWindow(h: HWND) callconv(cc) BOOL {
    return @intFromBool(SetActiveWindow(h) != 0 or wndOf(h) != null);
}

fn SetCapture(h: HWND) callconv(cc) HWND {
    const old = GetCapture();
    capture = wndOf(h);
    return old;
}

fn ReleaseCapture() callconv(cc) BOOL {
    capture = null;
    return 1;
}

fn GetCapture() callconv(cc) HWND {
    return if (capture) |c| c.hwnd else 0;
}

fn TrackMouseEvent(t: *w.TRACKMOUSEEVENT) callconv(cc) BOOL {
    const x = wndOf(t.hwndTrack) orelse return 0;
    if (t.dwFlags & w.TME_LEAVE != 0) x.track_leave = t.dwFlags & w.TME_CANCEL == 0;
    return 1;
}

pub fn GetKeyState(vk: i32) callconv(cc) i16 {
    if (vk < 0 or vk > 255) return 0;
    switch (vk) {
        1 => return if (msg_buttons & 1 != 0) @bitCast(@as(u16, 0x8000)) else 0,
        2 => return if (msg_buttons & 2 != 0) @bitCast(@as(u16, 0x8000)) else 0,
        4 => return if (msg_buttons & 0x10 != 0) @bitCast(@as(u16, 0x8000)) else 0,
        else => {},
    }
    const i: usize = @intCast(vk);
    var v: u16 = 0;
    if (keys_down[i]) v |= 0x8000;
    if (toggled[i]) v |= 1;
    return @bitCast(v);
}

// The buttons now, the keys as GetKeyState's:
fn GetAsyncKeyState(vk: i32) callconv(cc) i16 {
    const mask: u32 = switch (vk) {
        1 => 1,
        2 => 2,
        4 => 4,
        else => return GetKeyState(vk),
    };
    return if (buttons & mask != 0) @bitCast(@as(u16, 0x8000)) else 0;
}

// SYSTEM

pub fn GetSystemMetrics(i: i32) callconv(cc) i32 {
    if (!ensure()) return 0;
    const s = scale();
    const m = frameMetrics(info.dpi);
    return switch (i) {
        w.SM_CXSCREEN => info.width,
        w.SM_CYSCREEN => info.height,
        w.SM_CXFULLSCREEN => info.work.width(),
        w.SM_CYFULLSCREEN => info.work.height() - m.title,
        w.SM_CXMAXIMIZED => info.work.width() + 2 * m.b,
        w.SM_CYMAXIMIZED => info.work.height() + 2 * m.b,
        w.SM_CXVSCROLL, w.SM_CYHSCROLL => s.px(14),
        w.SM_CYCAPTION => m.title,
        w.SM_CXBORDER, w.SM_CYBORDER, w.SM_CXDLGFRAME, w.SM_CYDLGFRAME, w.SM_CXFRAME, w.SM_CYFRAME => m.b,
        w.SM_CXICON, w.SM_CYICON => s.px(32),
        // the cell a cursor is drawn in, the arrow smaller:
        w.SM_CXCURSOR, w.SM_CYCURSOR => s.px(32),
        w.SM_CXSMICON, w.SM_CYSMICON => s.px(16),
        w.SM_CYMENU => s.px(menus.bar_height),
        w.SM_CXSIZE, w.SM_CYSIZE => s.px(Theme.caption_width),
        w.SM_CXMIN => s.px(160),
        w.SM_CYMIN => m.title + s.px(48),
        w.SM_CXDOUBLECLK, w.SM_CYDOUBLECLK => 4,
        w.SM_MOUSEPRESENT => 1,
        w.SM_CMOUSEBUTTONS => 3,
        // the virtual screen: the one screen:
        76, 77 => 0, // SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN
        78 => info.width, // SM_CXVIRTUALSCREEN
        79 => info.height,
        80, 81 => 1, // SM_CMONITORS, SM_SAMEDISPLAYFORMAT
        45, 46 => 2 * s.line(1), // SM_CXEDGE, SM_CYEDGE: 2 lines, as Windows
        83, 84 => s.line(1), // SM_CXFOCUSBORDER
        // SM_CYVSCROLL, SM_CXHSCROLL, SM_CYVTHUMB, SM_CXHTHUMB:
        20, 21, 9, 10 => s.px(14),
        51 => m.title, // SM_CYSMCAPTION
        // SM_CXSMSIZE ... SM_CYMENUSIZE:
        52, 53, 54, 55 => s.px(Theme.caption_width),
        71, 72 => s.px(16), // SM_CXMENUCHECK
        68, 69 => 4, // SM_CXDRAG
        34 => s.px(160), // SM_CXMINTRACK
        35 => m.title + s.px(48),
        59 => info.width + 2 * m.b, // SM_CXMAXTRACK
        60 => info.height + 2 * m.b,
        else => 0,
    };
}

// At another DPI: the screen's value rescaled, sizes from the
// screen's DPI (without it, programs that scale GetSystemMetrics
// themselves scale it twice)
fn GetSystemMetricsForDpi(i: i32, dpi: UINT) callconv(cc) i32 {
    const v = GetSystemMetrics(i);
    if (dpi == 0 or dpi == info.dpi or info.dpi == 0) return v;
    return switch (i) {
        // the screen's and counts, not sizes:
        w.SM_CXSCREEN, w.SM_CYSCREEN, w.SM_CXFULLSCREEN, w.SM_CYFULLSCREEN, w.SM_CXMAXIMIZED, w.SM_CYMAXIMIZED, 59, 60 => v,
        // mouse there, buttons, wheel, monitors, remote:
        19, 43, 75, 80, 4096 => v,
        else => @intCast(@divTrunc(@as(i64, v) * dpi + info.dpi / 2, info.dpi)),
    };
}

fn GetDpiForWindow(h: HWND) callconv(cc) UINT {
    const x = wndOf(h) orelse return 0;
    return x.dpi();
}

fn GetDpiForSystem() callconv(cc) UINT {
    if (!ensure()) return 96;
    return info.dpi;
}

fn uiFont(out: *align(1) w.LOGFONTW, dpi: u32, pt: i32) void {
    var v = std.mem.zeroes(w.LOGFONTW);
    v.lfHeight = -@divTrunc(pt * @as(i32, @intCast(dpi)) + 36, 72);
    v.lfWeight = 400;
    v.lfCharSet = 1; // DEFAULT_CHARSET
    v.lfQuality = 5; // CLEARTYPE_QUALITY
    _ = w.toWide("Segoe UI", &v.lfFaceName);
    out.* = v;
}

// The settings asked of it: the work area, the frames' sizes and fonts
// (the UI's font, Segoe UI's name), the wheel, the effects (none:
// animations, high contrast, ClearType off), as Windows' defaults are
fn systemParameters(what: UINT, ui: UINT, p: usize, dpi_in: u32) BOOL {
    if (!ensure()) return 0;
    const dpi = if (dpi_in == 0) info.dpi else dpi_in;
    const px = struct {
        fn f(v: i32, d: u32) i32 {
            return @divTrunc(v * @as(i32, @intCast(d)) + 48, 96);
        }
    }.f;
    const u32p: ?*align(1) u32 = if (p != 0) @ptrFromInt(p) else null;
    switch (what) {
        0x0030 => { // SPI_GETWORKAREA
            const r: *w.RECT = @ptrFromInt(if (p != 0) p else return 0);
            r.* = info.work;
        },
        0x0029 => { // SPI_GETNONCLIENTMETRICS
            const m: [*]align(1) i32 = @ptrFromInt(if (p != 0) p else return 0);
            const size: u32 = @bitCast(m[0]);
            if (size != 500 and size != 504 and size != 340 and size != 344) return 0;
            const lfi = @sizeOf(w.LOGFONTW) / 4;
            m[1] = 1; // iBorderWidth
            m[2] = px(17, dpi); // iScrollWidth
            m[3] = px(17, dpi); // iScrollHeight
            m[4] = px(36, dpi); // iCaptionWidth
            m[5] = px(32, dpi); // iCaptionHeight
            uiFont(@ptrCast(m + 6), dpi, 9);
            m[6 + lfi] = px(22, dpi); // iSmCaptionWidth
            m[7 + lfi] = px(22, dpi); // iSmCaptionHeight
            uiFont(@ptrCast(m + 8 + lfi), dpi, 9);
            m[8 + 2 * lfi] = px(19, dpi); // iMenuWidth
            m[9 + 2 * lfi] = px(menus.bar_height, dpi); // iMenuHeight
            uiFont(@ptrCast(m + 10 + 2 * lfi), dpi, 9); // lfMenuFont
            uiFont(@ptrCast(m + 10 + 3 * lfi), dpi, 9); // lfStatusFont
            uiFont(@ptrCast(m + 10 + 4 * lfi), dpi, 9); // lfMessageFont
            // iPaddedBorderWidth:
            if (size == 504 or size == 344) m[10 + 5 * lfi] = 0;
        },
        // SPI_GETICONTITLELOGFONT:
        0x001F => uiFont(@ptrFromInt(if (p != 0) p else return 0), dpi, 9),
        0x002D => { // SPI_GETICONMETRICS: spacing, wrapping, the font
            const m: [*]align(1) i32 = @ptrFromInt(if (p != 0) p else return 0);
            if (@as(u32, @bitCast(m[0])) != 16 + @sizeOf(w.LOGFONTW)) return 0;
            m[1] = px(75, dpi); // iHorzSpacing
            m[2] = px(75, dpi); // iVertSpacing
            m[3] = 1; // iTitleWrap
            uiFont(@ptrCast(m + 4), dpi, 9);
        },
        // SPI_GETWHEELSCROLLLINES, CHARS:
        0x0068, 0x006C => (u32p orelse return 0).* = 3,
        0x0042 => { // SPI_GETHIGHCONTRAST: off
            const h: [*]align(1) u32 = @ptrFromInt(if (p != 0) p else return 0);
            h[1] = 0;
            @as(*align(1) usize, @ptrCast(h + 2)).* = 0;
        },
        0x0048 => (@as(?[*]align(1) i32, @ptrFromInt(p)) orelse return 0)[1] = 0, // SPI_GETANIMATION
        0x1020, 0x1042, 0x1048, 0x1002, 0x1004, 0x1012, 0x100A => (u32p orelse return 0).* = 0, // mouse vanish, client animation, ClearType, menu animation/fade, combo animation, ...
        // drag full windows, font smoothing, flat menus:
        0x0026, 0x004A, 0x1022 => (u32p orelse return 0).* = 1,
        // SPI_GETFONTSMOOTHINGTYPE: standard:
        0x200A => (u32p orelse return 0).* = 1,
        // SPI_GETFONTSMOOTHINGCONTRAST:
        0x200C => (u32p orelse return 0).* = 1200,
        // focus border width, height; caret width:
        0x200E, 0x2010, 0x2006 => (u32p orelse return 0).* = 1,
        0x0016 => (u32p orelse return 0).* = 1, // SPI_GETKEYBOARDDELAY
        0x000A => (u32p orelse return 0).* = 31, // SPI_GETKEYBOARDSPEED
        // mouse hover width, height:
        0x0062, 0x0064 => (u32p orelse return 0).* = 4,
        0x0066 => (u32p orelse return 0).* = 400, // SPI_GETMOUSEHOVERTIME
        0x001B => (u32p orelse return 0).* = 0, // SPI_GETMENUDROPALIGNMENT
        // SPI_GETFOREGROUNDLOCKTIMEOUT:
        0x2000 => (u32p orelse return 0).* = 200000,
        // the setters asked of it: taken, nothing kept:
        0x0049, 0x0043, 0x0057, 0x0014 => {},
        else => {
            _ = ui;
            return 0;
        },
    }
    return 1;
}

fn SystemParametersInfoW(what: UINT, ui: UINT, p: usize, _: UINT) callconv(cc) BOOL {
    return systemParameters(what, ui, p, 0);
}

fn SystemParametersInfoA(what: UINT, ui: UINT, p: usize, _: UINT) callconv(cc) BOOL {
    // not for the LOGFONTA forms:
    if (what == 0x0029 or what == 0x001F or what == 0x002D) return 0;
    return systemParameters(what, ui, p, 0);
}

fn SystemParametersInfoForDpi(what: UINT, ui: UINT, p: usize, _: UINT, dpi: UINT) callconv(cc) BOOL {
    return systemParameters(what, ui, p, dpi);
}

// CURSORS: ZWIN's shapes, their handles 1 (the arrow) to 7 and 9, as
// zwin.Client.Pointer has them (the arrow for the other system ones);
// a program's own (its resources, a .cur, CreateCursor) an icon with
// a point, its picture given to ZWIN
pub fn systemCursor(name: usize) HANDLE {
    return switch (name) {
        32644 => 2, // IDC_SIZEWE
        32645 => 3, // IDC_SIZENS
        32642 => 4, // IDC_SIZENWSE
        32643 => 5, // IDC_SIZENESW
        32649 => 6, // IDC_HAND
        32513 => 7, // IDC_IBEAM
        32700 => 9, // IDC_ZDOS_REVERSEARROW
        else => 1,
    };
}

fn LoadCursorW(inst: HANDLE, name: usize) callconv(cc) HANDLE {
    if (inst == 0) return systemCursor(name);
    const h = icons.cursorFromResource(inst, name, true, GetSystemMetrics(w.SM_CXCURSOR));
    return if (h != 0) h else 1;
}

fn LoadCursorA(inst: HANDLE, name: usize) callconv(cc) HANDLE {
    if (inst == 0) return systemCursor(name);
    const h = icons.cursorFromResource(inst, name, false, GetSystemMetrics(w.SM_CXCURSOR));
    return if (h != 0) h else 1;
}

// The program's icons at the system's size; the system's: their signs
fn LoadIconW(inst: HANDLE, name: usize) callconv(cc) HANDLE {
    // SM_CXICON:
    if (inst == 0) return icons.systemIcon(name, GetSystemMetrics(11));
    return icons.fromResource(inst, name, 0, 0, 0x40, true); // LR_DEFAULTSIZE
}

fn LoadIconA(inst: HANDLE, name: usize) callconv(cc) HANDLE {
    // SM_CXICON:
    if (inst == 0) return icons.systemIcon(name, GetSystemMetrics(11));
    return icons.fromResource(inst, name, 0, 0, 0x40, false); // LR_DEFAULTSIZE
}

// THE POINTER: the cursor's shape, or none over this program's
// client areas (it draws its own): SetCursor(NULL), or ShowCursor's
// count below 0 (Windows' rule)
pub var cursor: HANDLE = 1;
var cursor_count: i32 = 0;
var shape_now: u32 = 1;

pub var picture_now: HANDLE = 0; // the icon whose picture ZWIN has

fn pointerChanged() void {
    const on = cursor != 0 and cursor_count >= 0;
    const own = if (on and cursor > 9) icons.iconOf(cursor) else null;
    const shape: u32 = if (!on) 0 else if (own != null) 8 else if (cursor <= 7 or cursor == 9) @intCast(cursor) else 1;
    if (!ensure()) return;
    if (own) |i| {
        if (picture_now != cursor) {
            const fitted = icons.forScreen(i);
            defer if (fitted) |f| icons.free(f);
            const p = fitted orelse i;
            client.setPointerImage(p.px, p.w, p.h, @intCast(p.hot_x), @intCast(p.hot_y)) catch return;
            picture_now = cursor;
            shape_now = 8;
        }
    }
    if (shape == shape_now) return;
    shape_now = shape;
    client.setPointer(@enumFromInt(shape)) catch {};
}

pub fn SetCursor(h: HANDLE) callconv(cc) HANDLE {
    const old = cursor;
    cursor = h;
    pointerChanged();
    return old;
}

// The display count after it: +1 shown, -1 hidden
fn ShowCursor(show: BOOL) callconv(cc) i32 {
    cursor_count += if (show != 0) 1 else -1;
    pointerChanged();
    return cursor_count;
}

fn MessageBeep(_: UINT) callconv(cc) BOOL {
    return 1;
}

// THE TREE

pub fn GetParent(h: HWND) callconv(cc) HWND {
    const x = wndOf(h) orelse return 0;
    if (x.parent) |p| return p.hwnd;
    // a popup (a dialog): its owner
    if (x.style & w.WS_POPUP != 0) if (x.owner) |o| return o.hwnd;
    return 0;
}

pub fn IsWindow(h: HWND) callconv(cc) BOOL {
    return @intFromBool(wndOf(h) != null);
}

pub fn IsWindowVisible(h: HWND) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    return @intFromBool(x.shown());
}

pub fn EnableWindow(h: HWND, on: BOOL) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    const was_disabled = !x.enabled;
    x.enabled = on != 0;
    if (on != 0) x.style &= ~w.WS_DISABLED else x.style |= w.WS_DISABLED;
    if (was_disabled == (on == 0)) return @intFromBool(was_disabled);
    _ = send(x, w.WM_ENABLE, @intCast(on), 0);
    // disabled with the focus in it: the focus gone (a top-level one
    // keeps it as its last, back when it is active again):
    if (on == 0) if (focus) |f| if (f == x or IsChild(x.hwnd, f.hwnd) != 0) {
        f.top().focus = f;
        _ = SetFocus(0);
    };
    // a top-level window disabled: the windows it owns modal (ZWIN's
    // clicks and activation theirs) till it is enabled again:
    if (x.zw) |xz| for (slots.items) |s| {
        const o = s orelse continue;
        if (o.dead or o == x) continue;
        const ow = o.owner orelse continue;
        if (ow.top() != x) continue;
        if (o.zw) |*oz| client.setOwner(oz, xz.id, on == 0) catch {};
    };
    return @intFromBool(was_disabled);
}

fn IsWindowEnabled(h: HWND) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    return @intFromBool(x.enabled);
}

fn GetDlgCtrlID(h: HWND) callconv(cc) i32 {
    const x = wndOf(h) orelse return 0;
    return @truncate(x.id);
}

pub fn GetDlgItem(h: HWND, id: i32) callconv(cc) HWND {
    const x = wndOf(h) orelse return 0;
    for (x.children.items) |c| {
        if (c.id == id) return c.hwnd;
    }
    return 0;
}

pub fn IsChild(parent: HWND, h: HWND) callconv(cc) BOOL {
    const x = wndOf(h) orelse return 0;
    var p = x.parent;
    while (p) |n| : (p = n.parent) {
        if (n.hwnd == parent) return 1;
    }
    return 0;
}

// GW_HWNDFIRST 0, GW_HWNDLAST 1, GW_HWNDNEXT 2, GW_HWNDPREV 3,
// GW_OWNER 4, GW_CHILD 5 (siblings from the top)
fn GetWindow(h: HWND, cmd: UINT) callconv(cc) HWND {
    const x = wndOf(h) orelse return 0;
    if (cmd == 5) {
        const k = x.children.items;
        return if (k.len > 0) k[0].hwnd else 0;
    }
    if (cmd == 4) return 0;
    const p = x.parent orelse return 0;
    const k = p.children.items;
    const i = for (k, 0..) |c, n| {
        if (c == x) break n;
    } else return 0;
    return switch (cmd) {
        0 => k[0].hwnd,
        1 => k[k.len - 1].hwnd,
        2 => if (i + 1 < k.len) k[i + 1].hwnd else 0,
        3 => if (i > 0) k[i - 1].hwnd else 0,
        else => 0,
    };
}

// DRAG AND DROP: ZWIN's drags over this program's windows go to the
// window under the pointer or the nearest parent taking them: one
// registered with RegisterDragDrop (its IDropTarget, through
// OLE.ZDL), else one with WS_EX_ACCEPTFILES (DragAcceptFiles),
// which gets WM_DROPFILES; files an OLE target refuses go to such a
// window above it. zdos_user_drag is DoDragDrop's loop, OLE's.

const WS_EX_ACCEPTFILES: u32 = 0x10;
const WM_DROPFILES: UINT = 0x0233;
const MK_ALT: u32 = 0x20;

// Where the drag is now: an OLE target (refused: an OLE target
// passed over for the WM_DROPFILES window)
const DropTo = struct { hwnd: HWND, iface: usize = 0, refused: HWND = 0 };
var drop_to: ?DropTo = null;
var drop_data: ?[]u8 = null;
var drop_format: u32 = 0;
var ole_t: ?*const zdos.ole_api.Api = null;
// The top-level window last pressed with the left button
// (a drag's source)
var press_window: u32 = 0;
var source: ?struct { ctx: ?*anyopaque, step: zdos.user_api.DragStep, result: ?u32 = null, mods: u32 = 0 } = null;

fn oleTarget(x: *Wnd) usize {
    for (x.props.items) |p| {
        if (p.atom == 0 and std.ascii.eqlIgnoreCase(p.name, "OleDropTargetInterface")) return p.value;
    }
    return 0;
}

// MK_* of ZWIN's mods
fn dragKeys(mods: u32, button: bool) u32 {
    const M = zdos.Mod;
    var k: u32 = if (button) w.MK_LBUTTON else 0;
    if (mods & (M.left_shift | M.right_shift) != 0) k |= w.MK_SHIFT;
    if (mods & (M.left_ctrl | M.right_ctrl) != 0) k |= w.MK_CONTROL;
    if (mods & (M.left_alt | M.right_alt) != 0) k |= MK_ALT;
    return k;
}

fn oleDrop(what: u32, iface: usize, e: zwin.Event, z: zwin.Window, effect: *u32) void {
    if (ole_t == null) ole_t = zdos.library(zdos.ole_api.Api, "OLE") catch null;
    const o = ole_t orelse return;
    const data = drop_data orelse &.{};
    _ = o.zdos_ole_drop(what, iface, data.ptr, data.len, drop_format, dragKeys(e.b, what != 3), z.x + e.x, z.y + e.y, effect);
}

fn dropLeave(e: zwin.Event, z: zwin.Window) void {
    const d = drop_to orelse return;
    drop_to = null;
    var none: u32 = 0;
    if (d.iface != 0 and wndOf(d.hwnd) != null) oleDrop(2, d.iface, e, z, &none);
}

// Drag events (true: taken); a left press noted for drags from here
fn dragEvent(e: zwin.Event) bool {
    const K = zwin.EventKind;
    switch (e.kind) {
        K.button_down => {
            if (e.a == 1) press_window = e.window;
            return false;
        },
        K.drag_effect => if (source) |*sr| {
            sr.mods = e.b;
            _ = sr.step(sr.ctx, 1, e.a);
        },
        K.drag_end => if (source) |*sr| {
            sr.result = e.a;
        },
        K.drag_enter, K.drag_over, K.drag_leave, K.drag_drop => {
            const t = byZwin(e.window) orelse return true;
            const z = t.zw.?;
            if (e.kind == K.drag_enter) {
                if (drop_data) |d| a.free(d);
                drop_data = null;
                if (client.dragData(a)) |got| {
                    drop_data = got.data;
                    drop_format = got.format;
                }
            }
            switch (e.kind) {
                K.drag_leave => dropLeave(e, z),
                // the drop handled (Windows' is at once),
                // the data taken: the source told:
                K.drag_drop => {
                    dropped(e, z);
                    client.dragDone(z.id);
                },
                else => client.dragAnswer(z.id, if (t.enabled) dropOver(t, e, z) else blk: {
                    dropLeave(e, z);
                    break :blk 0;
                }),
            }
            if (e.kind == K.drag_leave or e.kind == K.drag_drop) {
                if (drop_data) |d| a.free(d);
                drop_data = null;
            }
        },
        else => return false,
    }
    return true;
}

// The effect a drop at the event's point would have
fn dropOver(t: *Wnd, e: zwin.Event, z: zwin.Window) u32 {
    const allowed = e.a & 7;
    const files = drop_format == zwin.Drop.files;
    const mh = t.menuHeight();
    var under: ?*Wnd = if (e.y < mh) t else childAt(t, e.x, e.y - mh).wnd;
    var ole: ?*Wnd = null;
    var accept: ?*Wnd = null;
    while (under) |n| : (under = n.parent) {
        if (ole == null and accept == null and oleTarget(n) != 0) ole = n;
        if (accept == null and n.ex & WS_EX_ACCEPTFILES != 0) accept = n;
        if (accept != null) break;
    }
    if (ole) |o| {
        const refused = if (drop_to) |d| d.refused == o.hwnd else false;
        if (!refused) {
            const iface = oleTarget(o);
            var effect = allowed;
            if (drop_to) |d| {
                if (d.hwnd == o.hwnd and d.iface == iface) oleDrop(1, iface, e, z, &effect) else {
                    dropLeave(e, z);
                    drop_to = .{ .hwnd = o.hwnd, .iface = iface };
                    oleDrop(0, iface, e, z, &effect);
                }
            } else {
                drop_to = .{ .hwnd = o.hwnd, .iface = iface };
                oleDrop(0, iface, e, z, &effect);
            }
            effect &= allowed;
            if (effect != 0 or !files or accept == null) return effect;
            // refused files: to the WM_DROPFILES window:
            dropLeave(e, z);
            drop_to = .{ .hwnd = accept.?.hwnd, .refused = o.hwnd };
        }
    }
    const f = accept orelse {
        dropLeave(e, z);
        return 0;
    };
    if (!files) {
        dropLeave(e, z);
        return 0;
    }
    if (drop_to) |d| {
        if (d.hwnd != f.hwnd or d.iface != 0) {
            dropLeave(e, z);
            drop_to = .{ .hwnd = f.hwnd };
        }
    } else drop_to = .{ .hwnd = f.hwnd };
    if (ole == null) drop_to.?.refused = 0;
    return if (allowed & zwin.Drop.copy != 0) zwin.Drop.copy else allowed & (~allowed +% 1);
}

fn dropped(e: zwin.Event, z: zwin.Window) void {
    const d = drop_to orelse return;
    drop_to = null;
    const x = wndOf(d.hwnd) orelse return;
    if (d.iface != 0) {
        var effect = e.a & 7;
        return oleDrop(3, d.iface, e, z, &effect);
    }
    const data = drop_data orelse return;
    if (drop_format != zwin.Drop.files) return;
    // DROPFILES (20 bytes), the paths in UTF-16, each with a 0, a 0:
    var units: usize = 1;
    var it = std.mem.tokenizeAny(u8, data, "\r\n");
    while (it.next()) |p| units += utf16Len(p) + 1;
    const h = clipboard.GlobalAlloc(0, 20 + 2 * units);
    if (h == 0) return;
    const mem: [*]u8 = @ptrFromInt(h);
    const o = screenOrigin(x);
    const pt: w.POINT = .{ .x = z.x + e.x - o[0], .y = z.y + e.y - o[1] };
    std.mem.writeInt(u32, mem[0..4], 20, .little);
    std.mem.writeInt(i32, mem[4..8], pt.x, .little);
    std.mem.writeInt(i32, mem[8..12], pt.y, .little);
    std.mem.writeInt(u32, mem[12..16], 0, .little);
    std.mem.writeInt(u32, mem[16..20], 1, .little); // wide
    const out: [*]align(1) u16 = @ptrCast(mem + 20);
    var at: usize = 0;
    it.reset();
    while (it.next()) |p| {
        var wb: [1024]u16 = undefined;
        const n = w.toWide(p, &wb);
        for (wb[0..n], 0..) |c, k| out[at + k] = c;
        out[at + n] = 0;
        at += n + 1;
    }
    out[at] = 0;
    // at once, its files read before the source is told (they may be
    // its temporary ones):
    _ = send(x, WM_DROPFILES, h, 0);
}

fn utf16Len(s: []const u8) usize {
    var n: usize = 0;
    var it = std.unicode.Utf8View.initUnchecked(s).iterator();
    while (it.nextCodepoint()) |cp| n += if (cp >= 0x10000) 2 else 1;
    return n;
}

// OLE's DoDragDrop: the drag started from the window pressed last,
// posted messages and paints dispatched meanwhile (input is the
// drag's), the step asked each time round
pub fn zdos_user_drag(data: ?[*]const u8, len: usize, effects: DWORD, format: DWORD, ctx: ?*anyopaque, step: zdos.user_api.DragStep) callconv(cc) DWORD {
    const failed: DWORD = 0xFFFFFFFF;
    if (!ready or source != null or buttons & 1 == 0 or press_window == 0) return failed;
    const bytes: []const u8 = if (data) |p| p[0..len] else &.{};
    client.dragStart(press_window, bytes, effects, format) catch return failed;
    // the button's up is the drag's, as Windows' loop takes it:
    buttons &= ~@as(u32, 1);
    source = .{ .ctx = ctx, .step = step };
    defer source = null;
    while (source.?.result == null) {
        var m: w.MSG = undefined;
        while (source.?.result == null) {
            const more = take(&m, 0, 0, 0, true) orelse break;
            if (!more) {
                // WM_QUIT: kept for the program's own loop:
                PostQuitMessage(@bitCast(@as(u32, @truncate(m.wParam))));
                client.dragCancel();
                pump();
                return source.?.result orelse 0;
            }
            if ((m.message >= 0x100 and m.message <= 0x109) or (m.message >= 0x200 and m.message <= 0x20E)) continue;
            _ = TranslateMessage(&m);
            _ = DispatchMessageW(&m);
        }
        if (source.?.result != null) break;
        if (step(ctx, 0, dragKeys(source.?.mods, true)) == 1) client.dragCancel();
        _ = client.waitAny(50) catch break;
    }
    return source.?.result orelse 0;
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
