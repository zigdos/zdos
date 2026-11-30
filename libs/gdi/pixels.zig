// PIXEL FORMATS: OpenGL's choice of a window's pixels.
// ZDOS has no OpenGL: one format, Windows' generic GDI one (32-bit colour,
// drawn to a window or bitmap by GDI); asked for OpenGL, there is none
// (a program then draws otherwise). SwapBuffers: nothing to swap.
const zdos = @import("zdos");
const core = @import("../gdi.zig");
const w = zdos.win32;
const cc = core.cc;
const HDC = w.HDC;
const BOOL = w.BOOL;
const UINT = w.UINT;
const PFD = zdos.gdi_api.PIXELFORMATDESCRIPTOR;

const PFD_DRAW_TO_WINDOW = 0x4;
const PFD_DRAW_TO_BITMAP = 0x8;
const PFD_SUPPORT_GDI = 0x10;
const PFD_SUPPORT_OPENGL = 0x20;
const PFD_GENERIC_FORMAT = 0x40;
const PFD_DOUBLEBUFFER = 0x1;

const generic: PFD = .{
    .nSize = @sizeOf(PFD),
    .nVersion = 1,
    .dwFlags = PFD_DRAW_TO_WINDOW | PFD_DRAW_TO_BITMAP | PFD_SUPPORT_GDI | PFD_GENERIC_FORMAT,
    .iPixelType = 0, // PFD_TYPE_RGBA
    .cColorBits = 32,
    .cRedBits = 8,
    .cRedShift = 16,
    .cGreenBits = 8,
    .cGreenShift = 8,
    .cBlueBits = 8,
    .cBlueShift = 0,
};

pub fn ChoosePixelFormat(dc: HDC, want: ?*const PFD) callconv(cc) i32 {
    const p = want orelse return 0;
    if (core.dcOf(dc) == null) return 0;
    if (p.dwFlags & (PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER) != 0) {
        return 0;
    }
    return 1;
}

// How many formats there are; the one asked for into out
pub fn DescribePixelFormat(dc: HDC, i: i32, size: UINT, out: ?*PFD) callconv(cc) i32 {
    if (core.dcOf(dc) == null) return 0;
    if (out) |o| {
        if (i != 1 or size < @sizeOf(PFD)) {
            return 0;
        }
        o.* = generic;
    }
    return 1;
}

pub fn SetPixelFormat(dc: HDC, i: i32, _: ?*const PFD) callconv(cc) BOOL {
    if (core.dcOf(dc) == null or i != 1) {
        return 0;
    }
    return 1;
}

pub fn GetPixelFormat(dc: HDC) callconv(cc) i32 {
    return if (core.dcOf(dc) != null) 1 else 0;
}

pub fn SwapBuffers(dc: HDC) callconv(cc) BOOL {
    return @intFromBool(core.dcOf(dc) != null);
}
