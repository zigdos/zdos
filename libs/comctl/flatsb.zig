// FLAT SCROLL BARS: the window's own scroll bars (USER's), drawn as
// they always are; the flat look's properties kept per call only.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../comctl.zig");
const w = zdos.win32;
const cc = core.cc;
const BOOL = w.BOOL;
const UINT = w.UINT;
const HWND = w.HWND;

pub fn InitializeFlatSB(_: HWND) callconv(cc) BOOL {
    return @intFromBool(core.setup());
}

pub fn UninitializeFlatSB(_: HWND) callconv(cc) i32 {
    return 0;
}

pub fn FlatSB_GetScrollInfo(h: HWND, bar: i32, si: ?*w.SCROLLINFO) callconv(cc) BOOL {
    const p = si orelse return 0;
    if (!core.setup()) return 0;
    return core.user.GetScrollInfo(h, bar, p);
}

pub fn FlatSB_SetScrollInfo(h: HWND, bar: i32, si: ?*const w.SCROLLINFO, redraw: BOOL) callconv(cc) i32 {
    const p = si orelse return 0;
    if (!core.setup()) return 0;
    return core.user.SetScrollInfo(h, bar, p, redraw);
}

pub fn FlatSB_GetScrollPos(h: HWND, bar: i32) callconv(cc) i32 {
    if (!core.setup()) return 0;
    return core.user.GetScrollPos(h, bar);
}

pub fn FlatSB_SetScrollPos(h: HWND, bar: i32, pos: i32, redraw: BOOL) callconv(cc) i32 {
    if (!core.setup()) return 0;
    return core.user.SetScrollPos(h, bar, pos, redraw);
}

pub fn FlatSB_GetScrollRange(h: HWND, bar: i32, lo: ?*i32, hi: ?*i32) callconv(cc) BOOL {
    const l = lo orelse return 0;
    const u = hi orelse return 0;
    if (!core.setup()) return 0;
    return core.user.GetScrollRange(h, bar, l, u);
}

pub fn FlatSB_SetScrollRange(h: HWND, bar: i32, lo: i32, hi: i32, redraw: BOOL) callconv(cc) i32 {
    if (!core.setup()) return 0;
    return core.user.SetScrollRange(h, bar, lo, hi, redraw);
}

pub fn FlatSB_ShowScrollBar(h: HWND, bar: i32, show: BOOL) callconv(cc) BOOL {
    if (!core.setup()) return 0;
    return core.user.ShowScrollBar(h, bar, show);
}

pub fn FlatSB_EnableScrollBar(h: HWND, bar: i32, arrows: UINT) callconv(cc) BOOL {
    if (!core.setup()) return 0;
    return core.user.EnableScrollBar(h, @bitCast(bar), arrows);
}

// WSB_PROP_*: the system's sizes, the style (FSB_REGULAR_MODE 0),
// no colours, no palette
fn prop(index: i32) usize {
    if (!core.setup()) return 0;
    const sm: i32 = switch (index) {
        0x1 => 20, // CYVSCROLL
        0x2 => 21, // CXHSCROLL
        0x4 => 3, // CYHSCROLL
        0x8 => 2, // CXVSCROLL
        0x10 => 10, // CXHTHUMB
        0x20 => 9, // CYVTHUMB
        else => return 0,
    };
    return @intCast(@max(0, core.user.GetSystemMetrics(sm)));
}

pub fn FlatSB_GetScrollProp(_: HWND, index: i32, out: ?*i32) callconv(cc) BOOL {
    const p = out orelse return 0;
    p.* = @intCast(prop(index));
    return 1;
}

pub fn FlatSB_GetScrollPropPtr(_: HWND, index: i32, out: ?*usize) callconv(cc) BOOL {
    const p = out orelse return 0;
    p.* = prop(index);
    return 1;
}

pub fn FlatSB_SetScrollProp(_: HWND, _: UINT, _: isize, _: BOOL) callconv(cc) BOOL {
    return 1;
}
