// THE CARET (CreateCaret ...): one for the program, owned by a window,
// shown by inverting its rectangle, or where its bitmap is white (as
// Windows: twice is none; a black one shows nothing), a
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
const SRCINVERT: u32 = 0x00660046;

var owner: HWND = 0;
var x: i32 = 0;
var y: i32 = 0;
var width: i32 = 1;
var height: i32 = 1;
var bitmap: HANDLE = 0; // CreateCaret's, the program's
var hidden: i32 = 1; // ShowCaret's count down to 0: shown
var on = false; // drawn now
var blink_ms: UINT = 530;

pub fn owns(h: HWND) bool {
    return owner != 0 and h == owner;
}

fn invert() void {
    const dc = core.GetDC(owner);
    if (dc == 0) return;
    if (bitmap != 0) {
        const mem = core.gdi_t.CreateCompatibleDC(dc);
        const old = core.gdi_t.SelectObject(mem, bitmap);
        _ = core.gdi_t.BitBlt(dc, x, y, width, height, mem, 0, 0, SRCINVERT);
        _ = core.gdi_t.SelectObject(mem, old);
        _ = core.gdi_t.DeleteDC(mem);
    } else _ = core.gdi_t.PatBlt(dc, x, y, width, height, DSTINVERT);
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

// bits: 0 a solid caret, 1 a gray one (solid here), else a bitmap
// with its own size
pub fn CreateCaret(h: HWND, bits: HANDLE, cx: i32, cy: i32) callconv(cc) BOOL {
    if (core.wndOf(h) == null) return 0;
    _ = DestroyCaret();
    owner = h;
    width = if (cx > 0) cx else core.scale().line(2);
    height = if (cy > 0) cy else core.scale().px(16);
    bitmap = 0;
    if (bits > 1 and core.gdiTable() != null) {
        var bm: extern struct { t: i32, w: i32, h: i32, wb: i32, planes: u16, bpp: u16, bits: ?*anyopaque } = undefined;
        if (core.gdi_t.GetObjectW(bits, @sizeOf(@TypeOf(bm)), &bm) != 0) {
            bitmap = bits;
            width = bm.w;
            height = bm.h;
        }
    }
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
