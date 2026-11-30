// WINDOW SUBCLASSING (SetWindowSubclass): a window's procedure
// replaced by COMCTL's, which calls the subclasses, the last set first;
// each passes on with DefSubclassProc, the last one to the
// window's own procedure. The chain goes at WM_NCDESTROY.
// TASK DIALOGS as message boxes: the text and the common buttons
// (custom ones as OK, Cancel ...); no verification box or links.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../comctl.zig");
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;
const BOOL = w.BOOL;
const HANDLE = w.HANDLE;

pub const SUBCLASSPROC = zdos.comctl_api.SUBCLASSPROC;

const Sub = struct { proc: SUBCLASSPROC, id: usize, ref: usize };

const Chain = struct {
    hwnd: HWND,
    own: w.WNDPROC, // the window's procedure before
    subs: std.ArrayListUnmanaged(Sub) = .empty, // the last set: called first
    at: usize = 0, // the one being called (from the top)
    depth: u32 = 0, // dispatches running through it
    gone: bool = false, // its last subclass removed while running
};

var chains: std.ArrayListUnmanaged(*Chain) = .empty;

fn chainOf(h: HWND) ?*Chain {
    for (chains.items) |c| if (c.hwnd == h and !c.gone) return c;
    return null;
}

// The chain a subclass passing on belongs to: one running (a gone
// one's callers too), else the window's
fn anyChainOf(h: HWND) ?*Chain {
    for (chains.items) |c| if (c.hwnd == h and c.depth > 0) return c;
    if (chainOf(h)) |c| return c;
    for (chains.items) |c| if (c.hwnd == h) return c;
    return null;
}

const GWLP_WNDPROC = -4;

// The next one down: a subclass, else the window's procedure
fn next(c: *Chain, h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) LRESULT {
    if (c.at == 0) return core.user.CallWindowProcW(c.own, h, msg, wp, lp);
    c.at -= 1;
    const s = c.subs.items[c.at];
    return s.proc(h, msg, wp, lp, s.id, s.ref);
}

fn dispatch(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const c = chainOf(h) orelse {
        // a gone chain's: on to the window's own procedure:
        if (anyChainOf(h)) |g| return core.user.CallWindowProcW(g.own, h, msg, wp, lp);
        return core.user.DefWindowProcW(h, msg, wp, lp);
    };
    const saved = c.at;
    c.at = c.subs.items.len;
    c.depth += 1;
    const r = next(c, h, msg, wp, lp);
    c.depth -= 1;
    // emptied while running: freed now (the window's end too):
    if (!c.gone) c.at = saved;
    if (c.gone and c.depth == 0) free(c);
    if (msg == w.WM_NCDESTROY) if (chainOf(h)) |live| drop(live);
    return r;
}

fn free(c: *Chain) void {
    for (chains.items, 0..) |o, i| if (o == c) {
        _ = chains.swapRemove(i);
        break;
    };
    c.subs.deinit(a);
    a.destroy(c);
}

// The window's own procedure back (if ours is still there); the
// chain freed, or once its dispatches end
fn drop(c: *Chain) void {
    const h = c.hwnd;
    if (!c.gone and core.user.IsWindow(h) != 0 and core.user.GetWindowLongPtrW(h, GWLP_WNDPROC) == @as(isize, @bitCast(@intFromPtr(&dispatch)))) {
        _ = core.user.SetWindowLongPtrW(h, GWLP_WNDPROC, @bitCast(@intFromPtr(c.own)));
    }
    c.gone = true;
    if (c.depth == 0) free(c);
}

pub fn SetWindowSubclass(h: HWND, proc: ?SUBCLASSPROC, id: usize, ref: usize) callconv(cc) BOOL {
    const p = proc orelse return 0;
    if (core.user.IsWindow(h) == 0) return 0;
    const c = chainOf(h) orelse blk: {
        const n = a.create(Chain) catch return 0;
        const own = core.user.GetWindowLongPtrW(h, GWLP_WNDPROC);
        n.* = .{ .hwnd = h, .own = @ptrFromInt(@as(usize, @bitCast(own))) };
        chains.append(a, n) catch {
            a.destroy(n);
            return 0;
        };
        _ = core.user.SetWindowLongPtrW(h, GWLP_WNDPROC, @bitCast(@intFromPtr(&dispatch)));
        break :blk n;
    };
    // the same procedure and id: its data changed:
    for (c.subs.items) |*s| if (s.proc == p and s.id == id) {
        s.ref = ref;
        return 1;
    };
    c.subs.append(a, .{ .proc = p, .id = id, .ref = ref }) catch return 0;
    return 1;
}

pub fn GetWindowSubclass(h: HWND, proc: ?SUBCLASSPROC, id: usize, ref: ?*usize) callconv(cc) BOOL {
    const c = chainOf(h) orelse return 0;
    for (c.subs.items) |s| if (s.proc == proc and s.id == id) {
        if (ref) |r| r.* = s.ref;
        return 1;
    };
    return 0;
}

pub fn RemoveWindowSubclass(h: HWND, proc: ?SUBCLASSPROC, id: usize) callconv(cc) BOOL {
    const c = chainOf(h) orelse return 0;
    for (c.subs.items, 0..) |s, i| if (s.proc == proc and s.id == id) {
        _ = c.subs.orderedRemove(i);
        if (c.at > i) c.at -= 1;
        if (c.subs.items.len == 0) drop(c);
        return 1;
    };
    return 0;
}

// The next one down; a chain emptied while running: the window's
// own procedure (as Windows)
pub fn DefSubclassProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const c = anyChainOf(h) orelse return core.user.DefWindowProcW(h, msg, wp, lp);
    if (c.gone) return core.user.CallWindowProcW(c.own, h, msg, wp, lp);
    return next(c, h, msg, wp, lp);
}

// TASK DIALOGS

const TDCBF_OK_BUTTON = 0x1;
const TDCBF_YES_BUTTON = 0x2;
const TDCBF_NO_BUTTON = 0x4;
const TDCBF_CANCEL_BUTTON = 0x8;
const TDCBF_RETRY_BUTTON = 0x10;
const TDCBF_CLOSE_BUTTON = 0x20;
const IDOK = 1;
const IDCANCEL = 2;
const IDRETRY = 4;
const IDYES = 6;
const IDNO = 7;
const IDCLOSE = 8;

// A string or a resource id of inst's
fn textOf(inst: HANDLE, p: usize, buf: []u16) []const u16 {
    if (p == 0) return &.{};
    if (p < 0x10000) {
        const n = core.user.LoadStringW(inst, @intCast(p), buf.ptr, @intCast(buf.len));
        return buf[0..@intCast(@max(n, 0))];
    }
    return std.mem.span(@as([*:0]const u16, @ptrFromInt(p)));
}

fn show(parent: HWND, inst: HANDLE, title_p: usize, main_p: usize, content_p: usize, buttons: u32, icon: usize, custom: []align(1) const zdos.comctl_api.TASKDIALOG_BUTTON) i32 {
    var tb: [256]u16 = undefined;
    var mb: [512]u16 = undefined;
    var cb: [1024]u16 = undefined;
    const title = textOf(inst, title_p, &tb);
    const main = textOf(inst, main_p, &mb);
    const content = textOf(inst, content_p, &cb);
    // the main instruction, a blank line, the content:
    var text: [1600]u16 = undefined;
    var n: usize = 0;
    for (main) |c| if (n < text.len - 1) {
        text[n] = c;
        n += 1;
    };
    if (main.len > 0 and content.len > 0) for ([_]u16{ '\n', '\n' }) |c| if (n < text.len - 1) {
        text[n] = c;
        n += 1;
    };
    for (content) |c| if (n < text.len - 1) {
        text[n] = c;
        n += 1;
    };
    text[n] = 0;
    var t0: [257]u16 = undefined;
    const tn = @min(title.len, 256);
    @memcpy(t0[0..tn], title[0..tn]);
    t0[tn] = 0;
    // the buttons: custom ones as OK (and Cancel, No for more):
    var kind: UINT = w.MB_OK;
    const yes_no = buttons & (TDCBF_YES_BUTTON | TDCBF_NO_BUTTON) != 0;
    if (custom.len >= 3) kind = w.MB_YESNOCANCEL else if (custom.len == 2) kind = w.MB_OKCANCEL else if (yes_no and buttons & TDCBF_CANCEL_BUTTON != 0) kind = w.MB_YESNOCANCEL else if (yes_no) kind = w.MB_YESNO else if (buttons & TDCBF_RETRY_BUTTON != 0) kind = w.MB_RETRYCANCEL else if (buttons & (TDCBF_CANCEL_BUTTON | TDCBF_CLOSE_BUTTON) != 0 and buttons & TDCBF_OK_BUTTON != 0) kind = w.MB_OKCANCEL;
    // TD_ERROR_ICON (-2), TD_WARNING_ICON (-1), TD_INFORMATION_ICON (-3):
    const icon_kind: UINT = switch (@as(isize, @bitCast(icon))) {
        -2 => w.MB_ICONERROR,
        -1 => 0x30,
        -3 => 0x40,
        else => 0,
    };
    const r = core.user.MessageBoxW(parent, @ptrCast(&text), @ptrCast(&t0), kind | icon_kind);
    if (custom.len > 0) {
        const pick: usize = switch (r) {
            IDOK, IDYES => 0,
            IDNO => 1,
            IDCANCEL => if (custom.len >= 3) 2 else if (custom.len == 2) 1 else 0,
            else => 0,
        };
        return custom[@min(pick, custom.len - 1)].nButtonID;
    }
    if (r == IDCANCEL and buttons & TDCBF_CLOSE_BUTTON != 0 and buttons & TDCBF_CANCEL_BUTTON == 0) return IDCLOSE;
    return r;
}

pub fn TaskDialog(parent: HWND, inst: HANDLE, title: usize, main: usize, content: usize, buttons: u32, icon: usize, pressed: ?*i32) callconv(cc) i32 {
    const r = show(parent, inst, title, main, content, if (buttons == 0) TDCBF_OK_BUTTON else buttons, icon, &.{});
    if (pressed) |p| p.* = r;
    return 0;
}

// THE CALLBACK (pfCallback): told the box's window once it is up
// (TDN_DIALOG_CONSTRUCTED, TDN_CREATED; found by a thread timer in
// the box's loop), the button pressed (TDN_BUTTON_CLICKED), the end
// (TDN_DESTROYED); TDM_CLICK_BUTTON to the window presses one. One
// task dialog at a time
const TDN_CREATED = 0;
const TDN_BUTTON_CLICKED = 2;
const TDN_DESTROYED = 5;
const TDN_DIALOG_CONSTRUCTED = 7;
const TDM_CLICK_BUTTON = 0x0400 + 102;
const WM_COMMAND = 0x0111;
const TaskCallback = *const fn (HWND, UINT, WPARAM, LPARAM, isize) callconv(cc) i32;

var task_cb: ?TaskCallback = null;
var task_data: isize = 0;
var task_box: HWND = 0;

fn taskSub(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM, _: usize, _: usize) callconv(cc) LRESULT {
    if (msg == TDM_CLICK_BUTTON) {
        _ = core.user.PostMessageW(h, WM_COMMAND, wp, 0);
        return 1;
    }
    return DefSubclassProc(h, msg, wp, lp);
}

fn onTaskTimer(_: HWND, _: UINT, id: usize, _: u32) callconv(cc) void {
    const box = core.user.GetActiveWindow();
    if (box == 0) return; // not up yet: the next tick
    _ = core.user.KillTimer(0, id);
    task_box = box;
    _ = SetWindowSubclass(box, taskSub, 1, 0);
    if (task_cb) |cb| {
        _ = cb(box, TDN_DIALOG_CONSTRUCTED, 0, 0, task_data);
        _ = cb(box, TDN_CREATED, 0, 0, task_data);
    }
}

pub fn TaskDialogIndirect(config: ?*const zdos.comctl_api.TASKDIALOGCONFIG, pressed: ?*i32, radio: ?*i32, verified: ?*BOOL) callconv(cc) i32 {
    const c = config orelse return @bitCast(@as(u32, 0x80070057));
    const custom: []align(1) const zdos.comctl_api.TASKDIALOG_BUTTON = if (c.pButtons) |b| b[0..c.cButtons] else &.{};
    task_cb = if (c.pfCallback != 0) @ptrFromInt(c.pfCallback) else null;
    task_data = c.lpCallbackData;
    task_box = 0;
    const timer = if (task_cb != null) core.user.SetTimer(0, 0, 10, onTaskTimer) else 0;
    const r = show(c.hwndParent, c.hInstance, c.pszWindowTitle, c.pszMainInstruction, c.pszContent, if (c.dwCommonButtons == 0 and custom.len == 0) TDCBF_OK_BUTTON else c.dwCommonButtons, c.pszMainIcon, custom);
    if (timer != 0) _ = core.user.KillTimer(0, timer);
    if (task_cb) |cb| {
        _ = cb(task_box, TDN_BUTTON_CLICKED, @intCast(@max(r, 0)), 0, task_data);
        _ = cb(task_box, TDN_DESTROYED, 0, 0, task_data);
    }
    task_cb = null;
    if (pressed) |p| p.* = r;
    if (radio) |p| p.* = c.nDefaultRadioButton;
    if (verified) |p| p.* = 0;
    return 0;
}
