// OPENGL.ZDL: OpenGL 1.2, extensions of 1.3 to 1.5, and WGL
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const sys = zdos.system;
const Api = zdos.opengl_api.Api;
const PFD = zdos.gdi_api.PIXELFORMATDESCRIPTOR;
const gl = @import("opengl/api.zig");
const context = @import("opengl/context.zig");
const cores = @import("ddraw/cores.zig");
const Card = @import("d3d/device.zig").Backend(sys.gpu);
const a = zdos.allocator;
const cc = w.cc;
const HDC = w.HDC;
const HWND = w.HWND;
const BOOL = w.BOOL;
const P = ?*anyopaque;

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("opengl/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 3, 1, 0 };
pub const zdos_optimize = .fast;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(2000000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| {
        @field(t, f.name) = if (@hasDecl(wgl, f.name)) &@field(wgl, f.name) else gl.find(f.name, f.type);
    }
    break :blk t;
};

fn user() ?*const zdos.user_api.Api {
    return zdos.library(zdos.user_api.Api, "USER") catch null;
}

fn gdi() ?*const zdos.gdi_api.Api {
    return zdos.library(zdos.gdi_api.Api, "GDI") catch null;
}

const Window = struct {
    c: context.Context,
    dc: HDC = 0,
    card: ?struct { client: sys.GpuClient, back: Card } = null,

    fn of(c: *context.Context) *Window {
        return @fieldParentPtr("c", c);
    }

    fn fit(x: *Window) void {
        const size = sizeOf(x.dc) orelse return;
        if (size[0] <= 0 or size[1] <= 0) return;
        x.c.resize(size[0], size[1]) catch x.c.fail(context.Error.out_of_memory);
    }

    // Of the window, or the bitmap of a memory DC
    fn sizeOf(dc: HDC) ?[2]i32 {
        if (user()) |u| {
            var r: w.RECT = undefined;
            const h = u.WindowFromDC(dc);
            if (h != 0) return if (u.GetClientRect(h, &r) != 0) .{ r.right, r.bottom } else null;
        }
        const g = gdi() orelse return null;
        var b: zdos.gdi_api.BITMAP = undefined;
        if (g.GetObjectW(g.GetCurrentObject(dc, 7), @sizeOf(@TypeOf(b)), &b) == 0) return null;
        return .{ b.bmWidth, @intCast(@abs(b.bmHeight)) };
    }

    // The finished picture as a GPU texture; 0: in memory
    fn picture(x: *Window) sys.gpu.Handle {
        const k = if (x.card) |*k| k else return 0;
        x.c.submit();
        return if (x.c.r.gpu != null and x.c.r.ahead) k.back.picture() else 0;
    }

    fn showGpu(x: *Window, dc: HDC) bool {
        const u = user() orelse return false;
        const h = u.WindowFromDC(dc);
        if (h == 0) return false;
        const p = x.picture();
        return p != 0 and u.zdos_user_picture(h, p, x.c.w, x.c.h) != 0;
    }

    fn show(x: *Window, dc: HDC) bool {
        const g = gdi() orelse return false;
        const c = &x.c;
        if (x.showGpu(dc)) return true;
        c.finish();
        if (c.w == 0) return false;
        const head: zdos.gdi_api.BITMAPINFOHEADER = .{ .biSize = 40, .biWidth = c.w, .biHeight = -c.h, .biPlanes = 1, .biBitCount = 32, .biCompression = 0, .biSizeImage = 0, .biXPelsPerMeter = 0, .biYPelsPerMeter = 0, .biClrUsed = 0, .biClrImportant = 0 };
        const h: u32 = @intCast(c.h);
        // a window DC may be older than the size of the window:
        const u = user();
        const hwnd = if (u) |t| t.WindowFromDC(dc) else 0;
        const to = if (hwnd != 0) u.?.GetDC(hwnd) else dc;
        defer if (hwnd != 0) {
            _ = u.?.ReleaseDC(hwnd, to);
        };
        return g.SetDIBitsToDevice(to, 0, 0, @intCast(c.w), h, 0, 0, 0, h, c.color.ptr, &head, 0) != 0;
    }
};

fn viewport(c: *context.Context) void {
    Window.of(c).fit();
}

fn windowOf(p: P) ?*Window {
    return @ptrCast(@alignCast(p));
}

const functions = blk: {
    @setEvalBranchQuota(100000);
    const fields = @typeInfo(Api).@"struct".fields[1..];
    var n: [fields.len][]const u8 = undefined;
    for (&n, fields) |*o, f| o.* = f.name;
    const all = n;
    break :blk all;
};

fn functionOf(name: []const u8) P {
    const table: [*]const usize = @ptrCast(&zdos_library);
    for (functions, 1..) |n, i| if (std.mem.eql(u8, n, name)) return @ptrFromInt(table[i]);
    return null;
}

const wgl = struct {
    pub fn wglCreateContext(dc: HDC) callconv(cc) P {
        if (dc == 0) return null;
        const shared = a.create(context.Shared) catch return null;
        shared.* = .{};
        const x = a.create(Window) catch {
            a.destroy(shared);
            return null;
        };
        x.* = .{ .c = .init(a, shared), .dc = dc };
        x.c.r.run = cores.run;
        if (sys.openGpu()) |c| {
            x.card = .{ .client = c, .back = .init(a, c.table, c.id) };
            x.c.r.gpu = x.card.?.back.hook();
        }
        gl.on_viewport = viewport;
        return x;
    }
    pub fn wglDeleteContext(p: P) callconv(cc) BOOL {
        const x = windowOf(p) orelse return 0;
        if (gl.current == &x.c) gl.current = null;
        x.c.deinit();
        if (x.card) |*c| {
            c.back.deinit();
            sys.closeGpu(c.client);
        }
        release(x.c.shared);
        a.destroy(x);
        return 1;
    }
    fn release(s: *context.Shared) void {
        s.users -= 1;
        if (s.users > 0) return;
        var i = s.textures.valueIterator();
        while (i.next()) |o| {
            o.*.free(a);
            a.destroy(o.*);
        }
        for (&s.zero) |*o| o.free(a);
        var k = s.buffers.valueIterator();
        while (k.next()) |b| {
            a.free(b.*.bytes);
            a.destroy(b.*);
        }
        var j = s.lists.valueIterator();
        while (j.next()) |l| l.*.free(a);
        s.textures.deinit(a);
        s.buffers.deinit(a);
        s.lists.deinit(a);
        a.destroy(s);
    }
    pub fn wglMakeCurrent(dc: HDC, p: P) callconv(cc) BOOL {
        if (gl.current) |c| c.submit();
        const x = windowOf(p) orelse {
            gl.current = null;
            return 1;
        };
        if (dc == 0) return 0;
        x.dc = dc;
        gl.current = &x.c;
        x.fit();
        return 1;
    }
    pub fn wglShareLists(p: P, q: P) callconv(cc) BOOL {
        const x = windowOf(p) orelse return 0;
        const y = windowOf(q) orelse return 0;
        if (x.c.shared == y.c.shared) return 1;
        y.c.submit();
        release(y.c.shared);
        y.c.shared = x.c.shared;
        x.c.shared.users += 1;
        return 1;
    }
    pub fn wglGetCurrentContext() callconv(cc) P {
        return if (gl.current) |c| Window.of(c) else null;
    }
    pub fn wglGetCurrentDC() callconv(cc) HDC {
        return if (gl.current) |c| Window.of(c).dc else 0;
    }
    pub fn wglSwapBuffers(dc: HDC) callconv(cc) BOOL {
        const x = Window.of(gl.current orelse return 0);
        const ok = x.show(if (dc == 0) x.dc else dc);
        pace();
        x.fit();
        return @intFromBool(ok);
    }
    pub fn wglSwapLayerBuffers(dc: HDC, planes: u32) callconv(cc) BOOL {
        return if (planes & 1 != 0) wglSwapBuffers(dc) else 0;
    }
    pub fn wglSwapMultipleBuffers(_: u32, _: P) callconv(cc) u32 {
        return 0;
    }

    // The later functions, under their ARB and EXT names too
    pub fn wglGetProcAddress(name: ?[*:0]const u8) callconv(cc) P {
        const n = std.mem.span(name orelse return null);
        if (functionOf(n)) |f| return f;
        if (std.mem.endsWith(u8, n, "ARB") or std.mem.endsWith(u8, n, "EXT")) return functionOf(n[0 .. n.len - 3]);
        return null;
    }
    pub fn wglGetDefaultProcAddress(name: ?[*:0]const u8) callconv(cc) P {
        return wglGetProcAddress(name);
    }
    pub fn wglSwapIntervalEXT(n: i32) callconv(cc) BOOL {
        if (n < 0) return 0;
        interval = n;
        return 1;
    }
    pub fn wglGetSwapIntervalEXT() callconv(cc) i32 {
        return interval;
    }
    pub fn wglGetExtensionsStringARB(_: HDC) callconv(cc) ?[*:0]const u8 {
        return "WGL_ARB_extensions_string WGL_EXT_extensions_string WGL_EXT_swap_control";
    }
    pub fn wglGetExtensionsStringEXT() callconv(cc) ?[*:0]const u8 {
        return wglGetExtensionsStringARB(0);
    }

    // For windows not made by USER (SDL): ends the frame as
    // wglSwapBuffers does, but the picture stays on the GPU. Returns
    // the handle for ZWIN (Op.picture); 0: call wglSwapBuffers.
    pub fn zdos_gl_picture(size: ?*[2]i32) callconv(cc) u32 {
        const x = Window.of(gl.current orelse return 0);
        const p = x.picture();
        if (size) |o| o.* = .{ x.c.w, x.c.h };
        if (p != 0) pace();
        return p;
    }

    // GDI PIXEL FORMATS

    pub fn wglChoosePixelFormat(dc: HDC, p: ?*const PFD) callconv(cc) i32 {
        return (gdi() orelse return 0).ChoosePixelFormat(dc, p);
    }
    pub fn wglDescribePixelFormat(dc: HDC, i: i32, n: u32, p: ?*PFD) callconv(cc) i32 {
        return (gdi() orelse return 0).DescribePixelFormat(dc, i, n, p);
    }
    pub fn wglGetPixelFormat(dc: HDC) callconv(cc) i32 {
        return (gdi() orelse return 0).GetPixelFormat(dc);
    }
    pub fn wglSetPixelFormat(dc: HDC, i: i32, p: ?*const PFD) callconv(cc) BOOL {
        return (gdi() orelse return 0).SetPixelFormat(dc, i, p);
    }

    pub fn wglCopyContext(p: P, q: P, mask: u32) callconv(cc) BOOL {
        const x = windowOf(p) orelse return 0;
        const y = windowOf(q) orelse return 0;
        if (mask != 0xFFFFF and mask != 0xFFFFFFFF) return 0;
        y.c.s = x.c.s;
        y.c.changed();
        return 1;
    }
    pub fn wglCreateLayerContext(dc: HDC, plane: i32) callconv(cc) P {
        return if (plane == 0) wglCreateContext(dc) else null;
    }
    pub fn wglDescribeLayerPlane(_: HDC, _: i32, _: i32, _: u32, _: P) callconv(cc) BOOL {
        return 0;
    }
    pub fn wglGetLayerPaletteEntries(_: HDC, _: i32, _: i32, _: i32, _: P) callconv(cc) i32 {
        return 0;
    }
    pub fn wglSetLayerPaletteEntries(_: HDC, _: i32, _: i32, _: i32, _: P) callconv(cc) i32 {
        return 0;
    }
    pub fn wglRealizeLayerPalette(_: HDC, _: i32, _: BOOL) callconv(cc) BOOL {
        return 0;
    }

    // FONTS: a list with a bitmap for each character

    pub fn wglUseFontBitmapsA(dc: HDC, first: u32, count: u32, list: u32) callconv(cc) BOOL {
        return fontBitmaps(dc, first, count, list);
    }
    pub fn wglUseFontBitmapsW(dc: HDC, first: u32, count: u32, list: u32) callconv(cc) BOOL {
        return fontBitmaps(dc, first, count, list);
    }
    pub fn wglUseFontOutlinesA(_: HDC, _: u32, _: u32, _: u32, _: f32, _: f32, _: i32, _: P) callconv(cc) BOOL {
        return 0;
    }
    pub fn wglUseFontOutlinesW(_: HDC, _: u32, _: u32, _: u32, _: f32, _: f32, _: i32, _: P) callconv(cc) BOOL {
        return 0;
    }

    fn fontBitmaps(dc: HDC, first: u32, count: u32, list: u32) BOOL {
        const c = gl.current orelse return 0;
        const g = gdi() orelse return 0;
        const mem = g.CreateCompatibleDC(dc);
        if (mem == 0) return 0;
        defer _ = g.DeleteDC(mem);
        _ = g.SelectObject(mem, g.GetCurrentObject(dc, 6));
        var m: w.TEXTMETRICW = undefined;
        if (g.GetTextMetricsW(mem, &m) == 0) return 0;
        const wide: usize = @intCast(std.mem.alignForward(i32, @max(1, m.tmMaxCharWidth) + 2, 8));
        const high: usize = @intCast(@max(1, m.tmHeight));
        const head: zdos.gdi_api.BITMAPINFOHEADER = .{ .biSize = 40, .biWidth = @intCast(wide), .biHeight = @intCast(high), .biPlanes = 1, .biBitCount = 32, .biCompression = 0, .biSizeImage = 0, .biXPelsPerMeter = 0, .biYPelsPerMeter = 0, .biClrUsed = 0, .biClrImportant = 0 };
        var bits: P = null;
        const picture = g.CreateDIBSection(mem, &head, 0, &bits, null, 0);
        if (picture == 0) return 0;
        defer _ = g.DeleteObject(picture);
        const old = g.SelectObject(mem, picture);
        defer _ = g.SelectObject(mem, old);
        const px = @as([*]u32, @ptrCast(@alignCast(bits orelse return 0)))[0 .. wide * high];
        _ = g.SetBkMode(mem, 1);
        _ = g.SetTextColor(mem, 0xFFFFFF);
        const rows = a.alloc(u8, wide / 8 * high) catch return 0;
        defer a.free(rows);
        const store = c.unpack;
        defer c.unpack = store;
        c.unpack = .{ .align_ = 1 };
        for (0..count) |i| {
            const unit: [1]u16 = .{@truncate(first + i)};
            @memset(px, 0);
            _ = g.TextOutW(mem, 0, 0, &unit, 1);
            var step: [1]i32 = .{0};
            _ = g.GetCharWidth32W(mem, unit[0], unit[0], &step);
            @memset(rows, 0);
            for (px, 0..) |v, k| if (v >> 8 & 0xFF > 127) {
                rows[k / 8] |= @as(u8, 0x80) >> @intCast(k % 8);
            };
            gl.named.glNewList(list + @as(u32, @intCast(i)), 0x1300);
            gl.named.glBitmap(@intCast(wide), @intCast(high), 0, @floatFromInt(m.tmDescent), @floatFromInt(step[0]), 0, rows.ptr);
            gl.named.glEndList();
        }
        return 1;
    }
};

// Refreshes of the display to a picture; 0: as fast as they come
var interval: i32 = 1;
var beat: sys.Refresh = .{};

fn pace() void {
    if (interval != 0) beat.wait(@intCast(interval));
}

comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
