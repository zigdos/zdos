// REBAR (ReBarWindow32): bands in one row, each holding a child
// window (a toolbar, a combo box ...); the last band reaches
// the right edge. The bar is as tall as its bands (whatever it's
// moved to), telling the parent RBN_HEIGHTCHANGE on a change.
// A band's child becomes the bar's (SetParent, as Windows'); its
// notifications go on to the bar's parent. Not here yet: several
// rows, grippers and dragging, band texts and pictures, chevrons.
const std = @import("std");
const toolbar = @import("toolbar.zig");
const zdos = @import("zdos");
const core = @import("../comctl.zig");
const w = zdos.win32;
const cc = core.cc;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;
const a = core.a;
const U = w.WM_USER;

const RB_INSERTBANDA = U + 1;
const RB_DELETEBAND = U + 2;
const RB_GETBARINFO = U + 3;
const RB_SETBARINFO = U + 4;
const RB_SETBANDINFOA = U + 6;
const RB_SETPARENT = U + 7;
const RB_GETRECT = U + 9;
const RB_INSERTBANDW = U + 10;
const RB_SETBANDINFOW = U + 11;
const RB_GETBANDCOUNT = U + 12;
const RB_GETROWCOUNT = U + 13;
const RB_GETROWHEIGHT = U + 14;
const RB_IDTOINDEX = U + 16;
const RB_SIZETORECT = U + 23;
const RB_GETBARHEIGHT = U + 27;
const RB_GETBANDINFOW = U + 28;
const RB_MINIMIZEBAND = U + 30;
const RB_MAXIMIZEBAND = U + 31;
const RB_SHOWBAND = U + 35;
const CCM_SETUNICODEFORMAT = 0x2005;
const CCM_SETVERSION = 0x2007;
const RBN_HEIGHTCHANGE: i32 = -831;
const WM_NOTIFY = 0x004E;

const RBBIM_STYLE = 0x0001;
const RBBIM_CHILD = 0x0010;
const RBBIM_CHILDSIZE = 0x0020;
const RBBIM_SIZE = 0x0040;
const RBBIM_ID = 0x0100;
const RBBIM_IDEALSIZE = 0x0200;
const RBBIM_LPARAM = 0x0400;
const RBBS_HIDDEN = 0x0008;

// Windows' REBARBANDINFOW; older programs pass a shorter cbSize
const BANDINFO = extern struct {
    cbSize: UINT,
    fMask: UINT,
    fStyle: UINT,
    clrFore: u32,
    clrBack: u32,
    lpText: usize,
    cch: UINT,
    iImage: i32,
    hwndChild: HWND,
    cxMinChild: UINT,
    cyMinChild: UINT,
    cx: UINT,
    hbmBack: usize,
    wID: UINT,
    cyChild: UINT,
    cyMaxChild: UINT,
    cyIntegral: UINT,
    cxIdeal: UINT,
    lParam: LPARAM,
    cxHeader: UINT,
    rcChevronLocation: w.RECT,
    uChevronState: UINT,
};

const Band = struct {
    child: HWND = 0,
    style: UINT = 0,
    cx_min: i32 = 0,
    cy_min: i32 = 0,
    cx: i32 = 100,
    id: UINT = 0,
    param: LPARAM = 0,
    ideal: UINT = 0,
};

const Bar = struct {
    bands: std.ArrayListUnmanaged(Band) = .empty,
    height: i32 = 0,
    busy: bool = false,
    etched: bool = false, // WS_BORDER's: etched lines above and below
};

pub fn register() void {
    core.register("ReBarWindow32", proc);
}

// A field there if the program's cbSize reaches past it
fn has(bi: *const BANDINFO, comptime field: []const u8) bool {
    return bi.cbSize >= @offsetOf(BANDINFO, field) + @sizeOf(@FieldType(BANDINFO, field));
}

fn setBand(h: HWND, b: *Band, bi: *const BANDINFO) void {
    if (bi.fMask & RBBIM_STYLE != 0) b.style = bi.fStyle;
    if (bi.fMask & RBBIM_CHILD != 0) {
        b.child = bi.hwndChild;
        if (b.child != 0 and core.user.GetParent(b.child) != h) _ = core.user.SetParent(b.child, h);
    }
    if (bi.fMask & RBBIM_CHILDSIZE != 0) {
        b.cx_min = @intCast(bi.cxMinChild);
        b.cy_min = @intCast(bi.cyMinChild);
    }
    if (bi.fMask & RBBIM_SIZE != 0) b.cx = @intCast(bi.cx);
    if (bi.fMask & RBBIM_ID != 0) b.id = bi.wID;
    if (bi.fMask & RBBIM_LPARAM != 0 and has(bi, "lParam")) b.param = bi.lParam;
    if (bi.fMask & RBBIM_IDEALSIZE != 0 and has(bi, "cxIdeal")) b.ideal = bi.cxIdeal;
}

fn pad(h: HWND) i32 {
    return core.px(h, 2);
}

// The bands' height and padding; no band shown: none (as Windows')
fn wantHeight(h: HWND, bar: *const Bar) i32 {
    var m: i32 = 0;
    var shown = false;
    for (bar.bands.items) |b| if (b.style & RBBS_HIDDEN == 0) {
        m = @max(m, b.cy_min);
        shown = true;
    };
    if (!shown) return 0;
    const st = core.state(Bar, h);
    const lines: i32 = if (st != null and st.?.etched) 2 * etch(h) else 0;
    return m + 2 * pad(h) + lines;
}

// An etched line's (two lines') height
fn etch(h: HWND) i32 {
    return 2 * core.line(h, 1);
}

// Our place in the parent
fn placeInParent(h: HWND) w.RECT {
    var r: w.RECT = undefined;
    _ = core.user.GetWindowRect(h, &r);
    var p: w.POINT = .{ .x = r.left, .y = r.top };
    _ = core.user.ScreenToClient(core.user.GetParent(h), &p);
    return w.RECT.xywh(p.x, p.y, r.width(), r.height());
}

fn layout(h: HWND, bar: *Bar) void {
    if (bar.busy) return;
    bar.busy = true;
    defer bar.busy = false;
    const want = wantHeight(h, bar);
    var me = placeInParent(h);
    if (me.height() != want) {
        _ = core.user.MoveWindow(h, me.left, me.top, me.width(), want, 1);
        me = placeInParent(h);
    }
    const p = pad(h);
    var x = p;
    var shown: usize = 0;
    for (bar.bands.items) |b| shown += @intFromBool(b.style & RBBS_HIDDEN == 0);
    var k: usize = 0;
    for (bar.bands.items) |b| {
        if (b.style & RBBS_HIDDEN != 0) {
            if (b.child != 0) _ = core.user.ShowWindow(b.child, w.SW_HIDE);
            continue;
        }
        k += 1;
        const last = k == shown;
        const bw = if (last) @max(b.cx_min, me.width() - p - x) else @max(b.cx, b.cx_min);
        if (b.child != 0) {
            const cy = @max(b.cy_min, 1);
            _ = core.user.MoveWindow(b.child, x, @divTrunc(want - cy, 2), bw, cy, 1);
        }
        x += bw + p;
    }
    if (want != bar.height) {
        bar.height = want;
        var nm: extern struct { hwndFrom: HWND, idFrom: usize, code: i32 } = .{ .hwndFrom = h, .idFrom = @intCast(core.user.GetDlgCtrlID(h)), .code = RBN_HEIGHTCHANGE };
        _ = core.user.SendMessageW(core.user.GetParent(h), WM_NOTIFY, nm.idFrom, @bitCast(@intFromPtr(&nm)));
    }
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    if (msg == w.WM_NCCREATE) {
        // WS_BORDER as Windows' rebar draws it: etched lines above and
        // below (not USER's frame round it):
        const GWL_STYLE = -16;
        const st = core.user.GetWindowLongW(h, GWL_STYLE);
        const made = core.make(Bar, h);
        if (st & @as(i32, w.WS_BORDER) != 0) {
            _ = core.user.SetWindowLongW(h, GWL_STYLE, st & ~@as(i32, w.WS_BORDER));
            if (core.state(Bar, h)) |b| b.etched = true;
        }
        return made;
    }
    const bar = core.state(Bar, h) orelse return core.user.DefWindowProcW(h, msg, wp, lp);
    switch (msg) {
        w.WM_NCDESTROY => {
            bar.bands.deinit(a);
            core.drop(Bar, h);
            return 0;
        },
        w.WM_SIZE => layout(h, bar),
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => {
            var ps: w.PAINTSTRUCT = undefined;
            const dc = core.user.BeginPaint(h, &ps);
            var r: w.RECT = undefined;
            _ = core.user.GetClientRect(h, &r);
            const t = core.themeOf(h);
            core.fill(dc, r, w.colorref(t.panel));
            if (bar.etched) {
                // as DrawEdge's EDGE_ETCHED, BF_TOP | BF_BOTTOM:
                const light = t.background & 0xFF > 0x80;
                const shadow = w.colorref(if (light) 0xA0A0A0 else t.border);
                const hi = w.colorref(if (light) 0xFFFFFF else 0x4A4946);
                const n = core.line(h, 1);
                core.fill(dc, .{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.top + n }, shadow);
                core.fill(dc, .{ .left = r.left, .top = r.top + n, .right = r.right, .bottom = r.top + 2 * n }, hi);
                core.fill(dc, .{ .left = r.left, .top = r.bottom - 2 * n, .right = r.right, .bottom = r.bottom - n }, shadow);
                core.fill(dc, .{ .left = r.left, .top = r.bottom - n, .right = r.right, .bottom = r.bottom }, hi);
            }
            // the parent's custom draw (a dark mode's background):
            var cd: toolbar.NMCUSTOMDRAW = .{ .hwndFrom = h, .idFrom = @intCast(@as(u32, @bitCast(core.user.GetDlgCtrlID(h)))), .code = toolbar.NM_CUSTOMDRAW, .dwDrawStage = toolbar.CDDS_PREPAINT, .hdc = dc, .rc = r, .dwItemSpec = 0, .uItemState = 0, .lItemlParam = 0 };
            _ = core.user.SendMessageW(core.user.GetParent(h), WM_NOTIFY, cd.idFrom, @bitCast(@intFromPtr(&cd)));
            _ = core.user.EndPaint(h, &ps);
            return 0;
        },
        // the children's, passed on (as Windows' rebar does):
        WM_NOTIFY, w.WM_COMMAND => return core.user.SendMessageW(core.user.GetParent(h), msg, wp, lp),
        RB_SETBARINFO => return 1,
        RB_GETBARINFO => return 1,
        RB_INSERTBANDW, RB_INSERTBANDA => {
            if (lp == 0) return 0;
            var b: Band = .{};
            setBand(h, &b, @ptrFromInt(@as(usize, @bitCast(lp))));
            const at: usize = if (@as(isize, @bitCast(wp)) < 0) bar.bands.items.len else @min(wp, bar.bands.items.len);
            bar.bands.insert(a, at, b) catch return 0;
            layout(h, bar);
            return 1;
        },
        RB_SETBANDINFOW, RB_SETBANDINFOA => {
            if (lp == 0 or wp >= bar.bands.items.len) return 0;
            setBand(h, &bar.bands.items[wp], @ptrFromInt(@as(usize, @bitCast(lp))));
            layout(h, bar);
            return 1;
        },
        RB_GETBANDINFOW => {
            if (lp == 0 or wp >= bar.bands.items.len) return 0;
            const bi: *BANDINFO = @ptrFromInt(@as(usize, @bitCast(lp)));
            const b = bar.bands.items[wp];
            if (bi.fMask & RBBIM_STYLE != 0) bi.fStyle = b.style;
            if (bi.fMask & RBBIM_CHILD != 0) bi.hwndChild = b.child;
            if (bi.fMask & RBBIM_CHILDSIZE != 0) {
                bi.cxMinChild = @intCast(b.cx_min);
                bi.cyMinChild = @intCast(b.cy_min);
            }
            if (bi.fMask & RBBIM_SIZE != 0) bi.cx = @intCast(b.cx);
            if (bi.fMask & RBBIM_ID != 0) bi.wID = b.id;
            if (bi.fMask & RBBIM_LPARAM != 0 and has(bi, "lParam")) bi.lParam = b.param;
            return 1;
        },
        RB_DELETEBAND => {
            if (wp >= bar.bands.items.len) return 0;
            _ = bar.bands.orderedRemove(wp);
            layout(h, bar);
            return 1;
        },
        RB_SHOWBAND => {
            if (wp >= bar.bands.items.len) return 0;
            const b = &bar.bands.items[wp];
            if (lp != 0) b.style &= ~@as(UINT, RBBS_HIDDEN) else b.style |= RBBS_HIDDEN;
            if (lp != 0 and b.child != 0) _ = core.user.ShowWindow(b.child, w.SW_SHOW);
            layout(h, bar);
            return 1;
        },
        RB_GETBANDCOUNT => return @intCast(bar.bands.items.len),
        RB_GETROWCOUNT => return if (bar.bands.items.len > 0) 1 else 0,
        RB_GETROWHEIGHT, RB_GETBARHEIGHT => return wantHeight(h, bar),
        RB_IDTOINDEX => {
            for (bar.bands.items, 0..) |b, i| if (b.id == wp) return @intCast(i);
            return -1;
        },
        RB_GETRECT => {
            if (lp == 0 or wp >= bar.bands.items.len) return 0;
            const out: *w.RECT = @ptrFromInt(@as(usize, @bitCast(lp)));
            var r: w.RECT = undefined;
            _ = core.user.GetClientRect(h, &r);
            var x: i32 = pad(h);
            for (bar.bands.items[0..wp]) |b| if (b.style & RBBS_HIDDEN == 0) {
                x += @max(b.cx, b.cx_min) + pad(h);
            };
            const b = bar.bands.items[wp];
            const last = wp + 1 == bar.bands.items.len;
            out.* = .{ .left = x, .top = 0, .right = if (last) r.right - pad(h) else x + @max(b.cx, b.cx_min), .bottom = r.bottom };
            return 1;
        },
        RB_SIZETORECT => {
            layout(h, bar);
            return 1;
        },
        RB_MAXIMIZEBAND, RB_MINIMIZEBAND => {
            layout(h, bar);
            return 0;
        },
        RB_SETPARENT => return @bitCast(core.user.GetParent(h)),
        CCM_SETUNICODEFORMAT, CCM_SETVERSION => return 1,
        else => return core.user.DefWindowProcW(h, msg, wp, lp),
    }
    return 0;
}
