// PIXEL FORMATS: 1 for OpenGL (two buffers, 24-bit depth, stencil),
// 2 for GDI. OPENGL.ZDL draws and shows format 1.
const zdos = @import("zdos");
const core = @import("../gdi.zig");
const w = zdos.win32;
const cc = core.cc;
const HDC = w.HDC;
const BOOL = w.BOOL;
const UINT = w.UINT;
const PFD = zdos.gdi_api.PIXELFORMATDESCRIPTOR;

const PFD_DOUBLEBUFFER = 0x1;
const PFD_DRAW_TO_WINDOW = 0x4;
const PFD_DRAW_TO_BITMAP = 0x8;
const PFD_SUPPORT_GDI = 0x10;
const PFD_SUPPORT_OPENGL = 0x20;
const PFD_GENERIC_FORMAT = 0x40;
const PFD_SWAP_COPY = 0x400;

const formats = [2]PFD{
    format(PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER | PFD_SWAP_COPY, 8),
    format(PFD_DRAW_TO_WINDOW | PFD_DRAW_TO_BITMAP | PFD_SUPPORT_GDI | PFD_GENERIC_FORMAT, 0),
};

// One for all windows of the program
var chosen: i32 = 0;

fn format(flags: u32, extra: u8) PFD {
    return .{
        .nSize = @sizeOf(PFD),
        .nVersion = 1,
        .dwFlags = flags,
        .iPixelType = 0, // PFD_TYPE_RGBA
        .cColorBits = 32,
        .cRedBits = 8,
        .cRedShift = 16,
        .cGreenBits = 8,
        .cGreenShift = 8,
        .cBlueBits = 8,
        .cBlueShift = 0,
        .cAlphaBits = extra,
        .cAlphaShift = extra * 3,
        .cDepthBits = extra * 3,
        .cStencilBits = extra,
    };
}

pub fn ChoosePixelFormat(dc: HDC, want: ?*const PFD) callconv(cc) i32 {
    const p = want orelse return 0;
    if (core.dcOf(dc) == null) return 0;
    if (p.dwFlags & (PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER) != 0) return 1;
    return 2;
}

// How many formats there are; the one asked for into out
pub fn DescribePixelFormat(dc: HDC, i: i32, size: UINT, out: ?*PFD) callconv(cc) i32 {
    if (core.dcOf(dc) == null) return 0;
    if (out) |o| {
        if (i < 1 or i > formats.len or size < @sizeOf(PFD)) return 0;
        o.* = formats[@intCast(i - 1)];
    }
    return formats.len;
}

pub fn SetPixelFormat(dc: HDC, i: i32, _: ?*const PFD) callconv(cc) BOOL {
    if (core.dcOf(dc) == null or i < 1 or i > formats.len) return 0;
    chosen = i;
    return 1;
}

pub fn GetPixelFormat(dc: HDC) callconv(cc) i32 {
    return if (core.dcOf(dc) != null) chosen else 0;
}

pub fn SwapBuffers(dc: HDC) callconv(cc) BOOL {
    if (core.dcOf(dc) == null) return 0;
    if (chosen != 1) return 1;
    const gl = zdos.library(zdos.opengl_api.Api, "OPENGL") catch return 0;
    return gl.wglSwapBuffers(dc);
}
