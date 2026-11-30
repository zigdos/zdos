// THE CARET (CreateCaret ...): one for the program, owned by a window,
// shown by inverting its rectangle (as Windows: twice is none), a
// blink by a timer of the owner's that USER answers itself. Hidden
// while its window paints (BeginPaint), shown again at the next blink.
const zdos = @import("zdos");
const core = @import("../user.zig");
const w = zdos.win32;
const cc = w.cc;
const HWND = w.HWND;
const HANDLE = w.HANDLE;
const BOOL = w.BOOL;
const UINT = w.UINT;

pub const timer_id: usize = 0x5A02;
const DSTINVERT: u32 = 0x00550009;

var owner: HWND = 0;
var x: i32 = 0;
var y: i32 = 0;
var width: i32 = 1;
var height: i32 = 1;
var hidden: i32 = 1; // ShowCaret's count down to 0: shown
var on = false; // drawn now
var blink_ms: UINT = 530;

pub fn owns(h: HWND) bool {
    return owner != 0 and h == owner;
}

fn invert() void {
    const dc = core.GetDC(owner);
    if (dc == 0) return;
    _ = core.gdi_t.PatBlt(dc, x, y, width, height, DSTINVERT);
    _ = core.ReleaseDC(owner, dc);
    on = !on;
}

fn off() void {
    if (on) invert();
}

// The timer's: drawn or not, if it may show
pub fn blink() void {
    if (owner == 0 or core.wndOf(owner) == null) return;
    if (hidden > 0) {
        off();
        return;
    }
    invert();
}

// BeginPaint's: the picture is about to be drawn over
pub fn painting(h: HWND) void {
    if (h == owner) on = false;
}

pub fn CreateCaret(h: HWND, _: HANDLE, cx: i32, cy: i32) callconv(cc) BOOL {
    if (core.wndOf(h) == null) return 0;
    _ = DestroyCaret();
    owner = h;
    width = if (cx > 0) cx else core.scale().line(2);
    height = if (cy > 0) cy else core.scale().px(16);
    x = 0;
    y = 0;
    hidden = 1;
    on = false;
    _ = core.SetTimer(h, timer_id, blink_ms, null);
    return 1;
}

pub fn DestroyCaret() callconv(cc) BOOL {
    if (owner == 0) return 0;
    if (core.wndOf(owner) != null) {
        off();
        _ = core.KillTimer(owner, timer_id);
    }
    owner = 0;
    on = false;
    return 1;
}

pub fn ShowCaret(h: HWND) callconv(cc) BOOL {
    if (owner == 0 or (h != 0 and h != owner)) return 0;
    if (hidden > 0) hidden -= 1;
    if (hidden == 0 and !on) invert();
    return 1;
}

pub fn HideCaret(h: HWND) callconv(cc) BOOL {
    if (owner == 0 or (h != 0 and h != owner)) return 0;
    hidden += 1;
    off();
    return 1;
}

pub fn SetCaretPos(px: i32, py: i32) callconv(cc) BOOL {
    if (owner == 0) return 0;
    const was = on;
    off();
    x = px;
    y = py;
    if (was) invert();
    return 1;
}

pub fn GetCaretPos(p: ?*w.POINT) callconv(cc) BOOL {
    (p orelse return 0).* = .{ .x = x, .y = y };
    return 1;
}

pub fn SetCaretBlinkTime(ms: UINT) callconv(cc) BOOL {
    blink_ms = @max(ms, 50);
    if (owner != 0) _ = core.SetTimer(owner, timer_id, blink_ms, null);
    return 1;
}

pub fn GetCaretBlinkTime() callconv(cc) UINT {
    return blink_ms;
}
