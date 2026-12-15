// COMCTL.ZDL: Win32's common controls (comctl32's) on USER and GDI.
// One copy per program.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const Api = zdos.comctl_api.Api;
const UserApi = zdos.user_api.Api;
const GdiApi = zdos.gdi_api.Api;
const images = @import("comctl/images.zig");
const imagecom = @import("comctl/imagecom.zig");
const toolbar = @import("comctl/toolbar.zig");
const comboex = @import("comctl/comboex.zig");
const rebar = @import("comctl/rebar.zig");
const sheets = @import("comctl/sheets.zig");
const subclass = @import("comctl/subclass.zig");
const tooltip = @import("comctl/tooltip.zig");
const link = @import("comctl/link.zig");
const ipaddress = @import("comctl/ipaddress.zig");
const flatsb = @import("comctl/flatsb.zig");

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("comctl/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

pub const cc = w.cc;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;
pub const a = zdos.allocator;

pub const zdos_library: Api = blk: {
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| {
        const M = for (.{ @This(), images, imagecom, toolbar, sheets, subclass, flatsb }) |m| {
            if (@hasDecl(m, f.name)) break m;
        } else @compileError("no " ++ f.name);
        @field(t, f.name) = &@field(M, f.name);
    }
    break :blk t;
};

pub var user: *const UserApi = undefined;
pub var gdi: *const GdiApi = undefined;
var registered = false;

pub fn InitCommonControls() callconv(cc) void {
    _ = setup();
}

// Ready once loaded, as comctl32 (its classes registered), whether
// or not the program calls InitCommonControls
pub fn zdosLibraryReady() void {
    _ = setup();
}

// Ignored: the controls' own text is English
pub fn InitMUILanguage(_: u16) callconv(cc) void {
    return;
}

// An icon at a size (LoadIconMetric: LIM_SMALL 0, LIM_LARGE 1,
// the system's sizes); S_OK, else E_FAIL
pub fn LoadIconWithScaleDown(inst: w.HANDLE, name: usize, cx: i32, cy: i32, out: ?*w.HANDLE) callconv(cc) i32 {
    const o = out orelse return @bitCast(@as(u32, 0x80070057)); // E_INVALIDARG
    if (!setup()) return @bitCast(@as(u32, 0x80004005));
    o.* = user.LoadImageW(inst, name, 1, cx, cy, 0); // IMAGE_ICON
    return if (o.* != 0) 0 else @bitCast(@as(u32, 0x80004005)); // E_FAIL
}

pub fn LoadIconMetric(inst: w.HANDLE, name: usize, metric: i32, out: ?*w.HANDLE) callconv(cc) i32 {
    if (!setup()) return @bitCast(@as(u32, 0x80004005));
    // SM_CXSMICON, SM_CXICON:
    const size = user.GetSystemMetrics(if (metric == 0) 49 else 11);
    return LoadIconWithScaleDown(inst, name, size, size, out);
}

pub fn InitCommonControlsEx(_: *const zdos.comctl_api.INITCOMMONCONTROLSEX) callconv(cc) w.BOOL {
    return @intFromBool(setup());
}

pub fn register(name: []const u8, proc: w.WNDPROC) void {
    registerStyled(name, 0, proc);
}

fn registerStyled(name: []const u8, style: u32, proc: w.WNDPROC) void {
    var wide: [40]u16 = undefined;
    _ = w.toWide(name, &wide);
    const wc: w.WNDCLASSEXW = .{
        .cbSize = @sizeOf(w.WNDCLASSEXW),
        .style = style,
        .lpfnWndProc = proc,
        .cbClsExtra = 0,
        .cbWndExtra = @sizeOf(usize),
        .hInstance = 0,
        .hIcon = 0,
        .hCursor = 1, // the arrow (USER's IDC_ARROW)
        .hbrBackground = 0,
        .lpszMenuName = 0,
        .lpszClassName = @intFromPtr(&wide),
        .hIconSm = 0,
    };
    _ = user.RegisterClassExW(&wc);
}

pub fn setup() bool {
    if (registered) return true;
    user = zdos.library(UserApi, "USER") catch return false;
    gdi = zdos.library(GdiApi, "GDI") catch return false;
    register("msctls_progress32", progressProc);
    registerStyled("msctls_statusbar32", w.CS_DBLCLKS, statusProc);
    toolbar.register();
    comboex.register();
    rebar.register();
    tooltip.register();
    link.register();
    ipaddress.register();
    user.zdos_user_common();
    registered = true;
    return true;
}

pub fn state(comptime T: type, h: HWND) ?*T {
    const p: usize = @bitCast(user.GetWindowLongPtrW(h, 0));
    return if (p == 0) null else @ptrFromInt(p);
}

pub fn make(comptime T: type, h: HWND) LRESULT {
    const st = a.create(T) catch return 0;
    st.* = .{};
    _ = user.SetWindowLongPtrW(h, 0, @bitCast(@intFromPtr(st)));
    return 1;
}

pub fn drop(comptime T: type, h: HWND) void {
    const st = state(T, h) orelse return;
    a.destroy(st);
    _ = user.SetWindowLongPtrW(h, 0, 0);
}

pub fn px(h: HWND, v: i32) i32 {
    return w.mulDiv(v, @intCast(user.GetDpiForWindow(h)), 96);
}

// A line's width, rounded down, at least 1 (gdi.Scale.line's)
pub fn line(h: HWND, v: i32) i32 {
    const p = @divFloor(@as(i64, v) * user.GetDpiForWindow(h), 96);
    return @intCast(@max(1, p));
}

// A window's look (USER's: its dialog's dark mode, else the
// system's), for the colours of controls drawn here
pub fn themeOf(h: w.HWND) *const zdos.gdi.Theme {
    return if (user.zdos_user_look(h) != 0) &zdos.gdi.dark else &zdos.gdi.light;
}

pub fn fill(dc: w.HDC, r: w.RECT, color: w.COLORREF) void {
    const b = gdi.CreateSolidBrush(color);
    _ = gdi.zdos_gdi_fill_rect(dc, &r, b);
    _ = gdi.DeleteObject(b);
}

// Two colors (0xRRGGBB) mixed, part of 255 of the first
pub fn mix(one: u32, two: u32, part: u32) u32 {
    var out: u32 = 0;
    for ([_]u5{ 16, 8, 0 }) |sh| out |= (((one >> sh & 0xFF) * part + (two >> sh & 0xFF) * (255 - part)) / 255) << sh;
    return out;
}

// PROGRESS BAR (msctls_progress32)

const PBM_SETRANGE = w.WM_USER + 1;
const PBM_SETPOS = w.WM_USER + 2;
const PBM_DELTAPOS = w.WM_USER + 3;
const PBM_SETSTEP = w.WM_USER + 4;
const PBM_STEPIT = w.WM_USER + 5;
const PBM_SETRANGE32 = w.WM_USER + 6;
const PBM_GETRANGE = w.WM_USER + 7;
const PBM_GETPOS = w.WM_USER + 8;

const Progress = struct { lo: i32 = 0, hi: i32 = 100, pos: i32 = 0, step: i32 = 10 };

fn progressProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    if (msg == w.WM_NCCREATE) return make(Progress, h);
    const p = state(Progress, h) orelse return user.DefWindowProcW(h, msg, wp, lp);
    const old = p.pos;
    switch (msg) {
        w.WM_NCDESTROY => {
            drop(Progress, h);
            return 0;
        },
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => {
            var ps: w.PAINTSTRUCT = undefined;
            const dc = user.BeginPaint(h, &ps);
            var r: w.RECT = undefined;
            _ = user.GetClientRect(h, &r);
            const t = themeOf(h);
            fill(dc, r, w.colorref(t.background));
            const track = r.inset(@max(1, px(h, 2)));
            const rad = px(h, 6);
            _ = gdi.SelectObject(dc, gdi.GetStockObject(w.NULL_PEN));
            _ = gdi.SelectObject(dc, gdi.GetStockObject(w.DC_BRUSH));
            _ = gdi.SetDCBrushColor(dc, w.colorref(t.face));
            _ = gdi.RoundRect(dc, track.left, track.top, track.right, track.bottom, rad, rad);
            const span = @max(1, p.hi - p.lo);
            const done = w.mulDiv(std.math.clamp(p.pos - p.lo, 0, span), track.width(), span);
            if (done > 0) {
                _ = gdi.SetDCBrushColor(dc, w.colorref(t.focus));
                _ = gdi.RoundRect(dc, track.left, track.top, track.left + @max(done, rad), track.bottom, rad, rad);
            }
            _ = user.EndPaint(h, &ps);
            return 0;
        },
        PBM_SETRANGE => {
            const v: usize = @bitCast(lp);
            p.lo = @as(i16, @bitCast(@as(u16, @truncate(v))));
            p.hi = @as(i16, @bitCast(@as(u16, @truncate(v >> 16))));
        },
        PBM_SETRANGE32 => {
            p.lo = @truncate(@as(isize, @bitCast(wp)));
            p.hi = @truncate(lp);
        },
        PBM_GETRANGE => return if (wp != 0) p.lo else p.hi,
        PBM_SETPOS => p.pos = @truncate(@as(isize, @bitCast(wp))),
        PBM_DELTAPOS => p.pos += @truncate(@as(isize, @bitCast(wp))),
        PBM_SETSTEP => {
            const was = p.step;
            p.step = @truncate(@as(isize, @bitCast(wp)));
            return was;
        },
        PBM_STEPIT => {
            p.pos += p.step;
            if (p.pos > p.hi) p.pos = p.lo + (p.pos - p.hi);
        },
        PBM_GETPOS => return p.pos,
        else => return user.DefWindowProcW(h, msg, wp, lp),
    }
    p.pos = std.math.clamp(p.pos, @min(p.lo, p.hi), @max(p.lo, p.hi));
    _ = user.InvalidateRect(h, null, 0);
    return old;
}

// STATUS BAR (msctls_statusbar32): along its parent's bottom (again
// at WM_SIZE, which programs pass on); SB_SETPARTS' right edges, -1:
// to the end

const SB_SETTEXTA = w.WM_USER + 1;
const SB_GETTEXTA = w.WM_USER + 2;
const SB_GETTEXTLENGTHA = w.WM_USER + 3;
const SB_SETPARTS = w.WM_USER + 4;
const SB_GETPARTS = w.WM_USER + 6;
const SB_SIMPLE = w.WM_USER + 9;
const SB_GETBORDERS = w.WM_USER + 7;
const SB_GETRECT = w.WM_USER + 10;
const SB_SETTEXTW = w.WM_USER + 11;
const SB_GETTEXTLENGTHW = w.WM_USER + 12;
const SB_GETTEXTW = w.WM_USER + 13;

const max_parts = 16;

const Status = struct {
    edges: [max_parts]i32 = @splat(-1),
    count: usize = 1,
    texts: [max_parts][128]u8 = undefined,
    lens: [max_parts]usize = @splat(0),
    // SBT_OWNERDRAW: the parent draws the part (WM_DRAWITEM), its data
    owner: [max_parts]bool = @splat(false),
    data: [max_parts]isize = @splat(0),
    parent_size: [2]i32 = .{ -1, -1 }, // placed for it
    // the grip held: the pointer to the parent's bottom right corner
    held: ?w.POINT = null,

    // Part i's left and right edges: -1 the bar's end, others never
    // before the part's left (a narrow bar: the first parts are empty,
    // the last ones keep their places)
    fn span(st: *const Status, i: usize, width: i32) [2]i32 {
        var left: i32 = 0;
        for (st.edges[0..i]) |e| left = if (e == -1) width else @max(left, e);
        const e = st.edges[i];
        return .{ left, if (e == -1) @max(left, width) else @max(left, e) };
    }
};

// CLICKS (NM_CLICK ... to the parent): the part, or -1 past the last
const NMMOUSE = extern struct {
    hdr: extern struct { hwndFrom: HWND, idFrom: usize, code: i32 },
    dwItemSpec: usize,
    dwItemData: usize = 0,
    pt: w.POINT,
    dwHitInfo: LPARAM = 0,
};
const NM_CLICK = -2;
const NM_DBLCLK = -3;
const NM_RCLICK = -5;
const NM_RDBLCLK = -6;

fn statusClick(h: HWND, st: *const Status, lp: LPARAM, code: i32) LRESULT {
    const x: i32 = @as(i16, @truncate(lp));
    const y: i32 = @as(i16, @truncate(lp >> 16));
    var r: w.RECT = undefined;
    _ = user.GetClientRect(h, &r);
    var part: usize = std.math.maxInt(usize);
    for (0..st.count) |i| {
        const at = st.span(i, r.right);
        if (x >= at[0] and x < at[1]) part = i;
    }
    const id: usize = @as(u32, @bitCast(user.GetDlgCtrlID(h)));
    var nm: NMMOUSE = .{ .hdr = .{ .hwndFrom = h, .idFrom = id, .code = code }, .dwItemSpec = part, .pt = .{ .x = x, .y = y } };
    return user.SendMessageW(user.GetParent(h), w.WM_NOTIFY, id, @bitCast(@intFromPtr(&nm)));
}

// THE SIZE GRIP (SBARS_SIZEGRIP): dots in the corner of a bar whose
// window can be sized
const SBARS_SIZEGRIP = 0x100;

fn gripRect(h: HWND) ?w.RECT {
    if (user.GetWindowLongW(h, w.GWL_STYLE) & SBARS_SIZEGRIP == 0) return null;
    const p = user.GetParent(h);
    if (@as(u32, @bitCast(user.GetWindowLongW(p, w.GWL_STYLE))) & w.WS_THICKFRAME == 0 or user.IsZoomed(p) != 0) return null;
    var r: w.RECT = undefined;
    _ = user.GetClientRect(h, &r);
    const n = px(h, 12);
    return .{ .left = r.right - n, .top = r.bottom - n, .right = r.right, .bottom = r.bottom };
}

fn drawGrip(h: HWND, dc: w.HDC, r: w.RECT, color: w.COLORREF) void {
    const dot = px(h, 2);
    const step = dot + line(h, 1);
    for (0..3) |row| for (0..3 - row) |col| {
        const right = r.right - px(h, 1) - @as(i32, @intCast(col)) * step;
        const bottom = r.bottom - px(h, 1) - @as(i32, @intCast(row)) * step;
        fill(dc, .{ .left = right - dot, .top = bottom - dot, .right = right, .bottom = bottom }, color);
    };
}

fn onGrip(h: HWND) bool {
    const g = gripRect(h) orelse return false;
    var p: w.POINT = undefined;
    _ = user.GetCursorPos(&p);
    _ = user.ScreenToClient(h, &p);
    return g.contains(p.x, p.y);
}

const SBT_OWNERDRAW: usize = 0x1000;
const DRAWITEMSTRUCT = extern struct { CtlType: u32, CtlID: u32, itemID: u32, itemAction: u32, itemState: u32, hwndItem: HWND, hDC: w.HDC, rcItem: w.RECT, itemData: usize };

fn place(h: HWND) void {
    const parent = user.GetParent(h);
    if (parent == 0) return;
    var r: w.RECT = undefined;
    _ = user.GetClientRect(parent, &r);
    const height = px(h, 24);
    _ = user.MoveWindow(h, 0, r.bottom - height, r.right, height, 1);
}

fn setText(st: *Status, part: usize, text: []const u8) void {
    if (part >= max_parts) return;
    st.lens[part] = @min(text.len, st.texts[part].len);
    @memcpy(st.texts[part][0..st.lens[part]], text[0..st.lens[part]]);
}

fn statusProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    if (msg == w.WM_NCCREATE) return make(Status, h);
    const st = state(Status, h) orelse return user.DefWindowProcW(h, msg, wp, lp);
    switch (msg) {
        w.WM_NCDESTROY => drop(Status, h),
        w.WM_CREATE => place(h),
        w.WM_SIZE => {
            // the parent's WM_SIZE passed on: the bar placed again when
            // the parent's size changed (its width or its height):
            const parent = user.GetParent(h);
            var pr: w.RECT = undefined;
            _ = user.GetClientRect(parent, &pr);
            const size = [2]i32{ pr.right - pr.left, pr.bottom - pr.top };
            if (size[0] != st.parent_size[0] or size[1] != st.parent_size[1]) {
                st.parent_size = size;
                place(h);
            }
        },
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => {
            var ps: w.PAINTSTRUCT = undefined;
            const dc = user.BeginPaint(h, &ps);
            var r: w.RECT = undefined;
            _ = user.GetClientRect(h, &r);
            // the window's look (a program's dark mode, else the system's):
            const t = themeOf(h);
            fill(dc, r, w.colorref(t.panel));
            fill(dc, .{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.top + line(h, 1) }, w.colorref(t.border));
            _ = gdi.SetBkMode(dc, w.TRANSPARENT);
            // the text close to its part's edges, as on Windows
            // (programs size the parts for that):
            var left: i32 = px(h, 4);
            for (0..st.count) |i| {
                const part = st.span(i, r.right);
                const right = part[1];
                // no room for it: nothing of it:
                if (right <= part[0]) continue;
                if (i > 0) left = part[0] + line(h, 1) + px(h, 4);
                var tr: w.RECT = .{ .left = left, .top = r.top, .right = right - px(h, 2), .bottom = r.bottom };
                if (st.owner[i]) {
                    // the parent draws it (its text and colours): from the
                    // last part's edge to its own, as Windows gives it:
                    const from = if (i == 0) r.left else part[0] + @max(1, px(h, 1));
                    var dis: DRAWITEMSTRUCT = .{ .CtlType = 0, .CtlID = @bitCast(user.GetDlgCtrlID(h)), .itemID = @intCast(i), .itemAction = 1, .itemState = 0, .hwndItem = h, .hDC = dc, .rcItem = .{ .left = from, .top = r.top + @max(1, px(h, 1)), .right = right, .bottom = r.bottom }, .itemData = @bitCast(st.data[i]) };
                    _ = gdi.SetTextColor(dc, w.colorref(t.text));
                    _ = user.SendMessageW(user.GetParent(h), 0x002B, @bitCast(@as(isize, user.GetDlgCtrlID(h))), @bitCast(@intFromPtr(&dis))); // WM_DRAWITEM
                    _ = gdi.SetBkMode(dc, w.TRANSPARENT);
                } else {
                    _ = gdi.SetTextColor(dc, w.colorref(t.text));
                    _ = gdi.zdos_gdi_draw_text_a(dc, &st.texts[i], @intCast(st.lens[i]), &tr, w.DT_SINGLELINE | w.DT_VCENTER | w.DT_NOPREFIX);
                }
                // a separator between parts this bar draws (owner-drawn
                // ones are the parent's, edge to edge):
                if (i + 1 < st.count and !st.owner[i] and !st.owner[i + 1]) fill(dc, .{ .left = right, .top = r.top + 2 * line(h, 1), .right = right + line(h, 1), .bottom = r.bottom - line(h, 1) }, w.colorref(mix(t.border, t.panel, 128)));
            }
            if (gripRect(h)) |g| drawGrip(h, dc, g, w.colorref(t.text_dim));
            _ = user.EndPaint(h, &ps);
            return 0;
        },
        w.WM_SETCURSOR => {
            if (!onGrip(h)) return user.DefWindowProcW(h, msg, wp, lp);
            _ = user.SetCursor(user.LoadCursorW(0, 32642)); // IDC_SIZENWSE
            return 1;
        },
        w.WM_LBUTTONDOWN => {
            if (!onGrip(h)) return user.DefWindowProcW(h, msg, wp, lp);
            var r: w.RECT = undefined;
            var p: w.POINT = undefined;
            _ = user.GetWindowRect(user.GetParent(h), &r);
            _ = user.GetCursorPos(&p);
            st.held = .{ .x = r.right - p.x, .y = r.bottom - p.y };
            _ = user.SetCapture(h);
        },
        w.WM_MOUSEMOVE => if (st.held) |from| {
            const parent = user.GetParent(h);
            var r: w.RECT = undefined;
            var p: w.POINT = undefined;
            _ = user.GetWindowRect(parent, &r);
            _ = user.GetCursorPos(&p);
            // SM_CXMINTRACK, SM_CYMINTRACK; SWP_NOMOVE | SWP_NOZORDER |
            // SWP_NOACTIVATE:
            const cx = @max(user.GetSystemMetrics(34), p.x + from.x - r.left);
            const cy = @max(user.GetSystemMetrics(35), p.y + from.y - r.top);
            if (cx != r.width() or cy != r.height()) _ = user.SetWindowPos(parent, 0, 0, 0, cx, cy, 0x2 | 0x4 | 0x10);
        },
        w.WM_LBUTTONUP => if (st.held != null) {
            st.held = null;
            _ = user.ReleaseCapture();
        } else {
            _ = statusClick(h, st, lp, NM_CLICK);
        },
        w.WM_LBUTTONDBLCLK => if (!onGrip(h)) {
            _ = statusClick(h, st, lp, NM_DBLCLK);
        },
        w.WM_RBUTTONDBLCLK => _ = statusClick(h, st, lp, NM_RDBLCLK),
        // not taken: WM_CONTEXTMENU (DefWindowProc's):
        w.WM_RBUTTONUP => if (statusClick(h, st, lp, NM_RCLICK) == 0) return user.DefWindowProcW(h, msg, wp, lp),
        SB_SETPARTS => {
            st.count = @min(@max(wp, 1), max_parts);
            if (lp != 0) {
                const edges: [*]const i32 = @ptrFromInt(@as(usize, @bitCast(lp)));
                @memcpy(st.edges[0..st.count], edges[0..st.count]);
            }
            _ = user.InvalidateRect(h, null, 0);
            return 1;
        },
        SB_GETPARTS => {
            if (lp != 0) {
                const out: [*]i32 = @ptrFromInt(@as(usize, @bitCast(lp)));
                @memcpy(out[0..@min(wp, st.count)], st.edges[0..@min(wp, st.count)]);
            }
            return @intCast(st.count);
        },
        SB_SETTEXTW, w.WM_SETTEXT => {
            const part = if (msg == w.WM_SETTEXT) 0 else wp & 0xFF;
            if (msg != w.WM_SETTEXT and part < max_parts) {
                st.owner[part] = wp & SBT_OWNERDRAW != 0;
                st.data[part] = lp;
            }
            var buf: [128]u8 = undefined;
            const t = if (lp == 0) "" else w.fromWide(@ptrFromInt(@as(usize, @bitCast(lp))), -1, &buf);
            setText(st, part, t);
            _ = user.InvalidateRect(h, null, 0);
            return 1;
        },
        SB_SETTEXTA => {
            const t = if (lp == 0) "" else std.mem.span(@as([*:0]const u8, @ptrFromInt(@as(usize, @bitCast(lp)))));
            setText(st, wp & 0xFF, t);
            _ = user.InvalidateRect(h, null, 0);
            return 1;
        },
        // a part's rectangle: from the last part's edge to its own:
        SB_GETRECT => {
            if (wp >= st.count or lp == 0) return 0;
            var r: w.RECT = undefined;
            _ = user.GetClientRect(h, &r);
            const out: *w.RECT = @ptrFromInt(@as(usize, @bitCast(lp)));
            const part = st.span(wp, r.right);
            out.* = .{ .left = part[0], .top = r.top, .right = part[1], .bottom = r.bottom };
            return 1;
        },
        // the borders: none around, the room between parts:
        SB_GETBORDERS => {
            if (lp == 0) return 0;
            const out: *[3]i32 = @ptrFromInt(@as(usize, @bitCast(lp)));
            out.* = .{ 0, px(h, 2), px(h, 2) };
            return 1;
        },
        SB_GETTEXTW, SB_GETTEXTA => {
            const part = wp & 0xFF;
            if (part >= max_parts) return 0;
            // an owner-drawn part: its value:
            if (st.owner[part]) return st.data[part];
            const t = st.texts[part][0..st.lens[part]];
            if (lp != 0) {
                if (msg == SB_GETTEXTA) {
                    const out: [*]u8 = @ptrFromInt(@as(usize, @bitCast(lp)));
                    @memcpy(out[0..t.len], t);
                    out[t.len] = 0;
                } else {
                    const out: [*]u16 = @ptrFromInt(@as(usize, @bitCast(lp)));
                    _ = w.toWide(t, out[0 .. t.len + 1]);
                }
            }
            return @intCast(t.len);
        },
        // the length; the high word the kind (SBT_OWNERDRAW: no text):
        SB_GETTEXTLENGTHW, SB_GETTEXTLENGTHA => {
            const part = wp & 0xFF;
            if (part >= max_parts) return 0;
            if (st.owner[part]) return SBT_OWNERDRAW << 16;
            return @intCast(st.lens[part]);
        },
        SB_SIMPLE => {
            st.count = 1;
            st.edges[0] = -1;
            _ = user.InvalidateRect(h, null, 0);
        },
        else => return user.DefWindowProcW(h, msg, wp, lp),
    }
    return 0;
}

pub fn CreateStatusWindowW(st: i32, text: ?[*:0]const u16, parent: HWND, id: UINT) callconv(cc) HWND {
    if (!setup()) return 0;
    var name: [20]u16 = undefined;
    _ = w.toWide("msctls_statusbar32", &name);
    return user.CreateWindowExW(0, @intFromPtr(&name), text, @bitCast(st), 0, 0, 0, 0, parent, id, 0, 0);
}

// An up-down control (USER's msctls_updown32) with its buddy, range
// and position set
pub fn CreateUpDownControl(st: u32, x: i32, y: i32, cx: i32, cy: i32, parent: HWND, id: i32, inst: usize, buddy: HWND, upper: i32, lower: i32, pos: i32) callconv(cc) HWND {
    if (!setup()) return 0;
    var name: [20]u16 = undefined;
    _ = w.toWide("msctls_updown32", &name);
    const h = user.CreateWindowExW(0, @intFromPtr(&name), null, st, x, y, cx, cy, parent, @intCast(@as(u32, @bitCast(id))), inst, 0);
    if (h == 0) return 0;
    const UDM_SETRANGE = 0x465;
    const UDM_SETPOS = 0x467;
    const UDM_SETBUDDY = 0x469;
    const range: u32 = @as(u32, @as(u16, @truncate(@as(u32, @bitCast(upper))))) | @as(u32, @as(u16, @truncate(@as(u32, @bitCast(lower))))) << 16;
    _ = user.SendMessageW(h, UDM_SETBUDDY, buddy, 0);
    _ = user.SendMessageW(h, UDM_SETRANGE, 0, @bitCast(@as(usize, range)));
    _ = user.SendMessageW(h, UDM_SETPOS, 0, @as(u16, @truncate(@as(u32, @bitCast(pos)))));
    return h;
}

pub fn CreateStatusWindowA(st: i32, text: ?[*:0]const u8, parent: HWND, id: UINT) callconv(cc) HWND {
    var wide: [256]u16 = undefined;
    _ = w.toWide(if (text) |t| std.mem.span(t) else "", &wide);
    return CreateStatusWindowW(st, @ptrCast(&wide), parent, id);
}

// The version programs check (Windows' 6.10): what's here
pub fn DllGetVersion(info: ?*w.DLLVERSIONINFO) callconv(cc) i32 {
    const i = info orelse return @bitCast(@as(u32, 0x80070057)); // E_INVALIDARG
    if (i.cbSize < @sizeOf(w.DLLVERSIONINFO)) return @bitCast(@as(u32, 0x80070057));
    i.dwMajorVersion = 6;
    i.dwMinorVersion = 10;
    i.dwBuildNumber = 0;
    i.dwPlatformID = 2; // DLLVER_PLATFORM_NT
    return 0;
}

// USER's TrackMouseEvent
pub fn _TrackMouseEvent(t: ?*w.TRACKMOUSEEVENT) callconv(cc) w.BOOL {
    if (!setup()) return 0;
    return user.TrackMouseEvent(t orelse return 0);
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
