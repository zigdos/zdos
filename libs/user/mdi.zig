// MDI'S WINDOW PROCEDURES: a frame's and a child's default handling.
// There is no MDICLIENT class yet: a frame fits its client window
// (whatever it is) to itself and gives it the focus; a child is a
// window like the others.
const zdos = @import("zdos");
const core = @import("../user.zig");
const w = zdos.win32;
const cc = w.cc;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;

pub fn DefFrameProcW(h: HWND, client: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    if (client != 0) switch (msg) {
        w.WM_SIZE => {
            const lw: u32 = @truncate(@as(usize, @bitCast(lp)));
            _ = core.MoveWindow(client, 0, 0, @intCast(lw & 0xFFFF), @intCast(lw >> 16), 1);
            return 0;
        },
        w.WM_SETFOCUS => {
            _ = core.SetFocus(client);
            return 0;
        },
        else => {},
    };
    return core.DefWindowProcW(h, msg, wp, lp);
}

pub fn DefFrameProcA(h: HWND, client: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    return DefFrameProcW(h, client, msg, wp, lp);
}

pub fn DefMDIChildProcW(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    return core.DefWindowProcW(h, msg, wp, lp);
}

pub fn DefMDIChildProcA(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    return core.DefWindowProcA(h, msg, wp, lp);
}
