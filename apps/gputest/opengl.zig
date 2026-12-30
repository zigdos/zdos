// OpenGL scenes by the CPU and on the GPU: the points must have
// their colors, and the pictures must match
const std = @import("std");
const gpu = @import("drv").gpu;
const libs = @import("libs");
const report = @import("report.zig");
const context = libs.context;
const G = libs.api.named;
const cc: std.builtin.CallingConvention = if (@import("builtin").cpu.arch == .x86) .{ .x86_stdcall = .{} } else @import("drv").cc;

const size = 128;
const Card = libs.dev.Backend(gpu);

fn fun(comptime name: []const u8, comptime A: []const type) *const Fn(A) {
    return libs.api.find(name, *const Fn(A));
}
fn Fn(comptime A: []const type) type {
    var p: [A.len]std.builtin.Type.Fn.Param = undefined;
    for (&p, A) |*o, T| o.* = .{ .is_generic = false, .is_noalias = false, .type = T };
    const all = p;
    return @Type(.{ .@"fn" = .{ .calling_convention = cc, .is_generic = false, .is_var_args = false, .return_type = void, .params = &all } });
}
const F = f32;
const V = ?[*]const f32;
const vertex2 = fun("glVertex2f", &.{ F, F });
const vertex3 = fun("glVertex3f", &.{ F, F, F });
const color3 = fun("glColor3f", &.{ F, F, F });
const color4b = fun("glColor4ub", &.{ u8, u8, u8, u8 });
const normal3 = fun("glNormal3f", &.{ F, F, F });
const coord2 = fun("glTexCoord2f", &.{ F, F });
const coord4 = fun("glTexCoord4f", &.{ F, F, F, F });
const multi2 = fun("glMultiTexCoord2f", &.{ u32, F, F });
const translate = fun("glTranslatef", &.{ F, F, F });
const scale = fun("glScalef", &.{ F, F, F });
const rotate = fun("glRotated", &.{ f64, f64, f64, f64 });
const lightv = fun("glLightfv", &.{ u32, u32, V });
const materialv = fun("glMaterialfv", &.{ u32, u32, V });
const material = fun("glMaterialf", &.{ u32, u32, F });
const fogi = fun("glFogi", &.{ u32, i32 });
const fogf = fun("glFogf", &.{ u32, F });
const fogv = fun("glFogfv", &.{ u32, V });
const envi = fun("glTexEnvi", &.{ u32, u32, i32 });
const envv = fun("glTexEnvfv", &.{ u32, u32, V });
const geni = fun("glTexGeni", &.{ u32, u32, i32 });
const genv = fun("glTexGenfv", &.{ u32, u32, V });
const parami = fun("glTexParameteri", &.{ u32, u32, i32 });
const rect = fun("glRectf", &.{ F, F, F, F });
const position = fun("glRasterPos2i", &.{ i32, i32 });

const Point = struct { u32, u32, u32 }; // x, y from the lowest row, 0xRRGGBB
const Scene = struct { name: []const u8, draw: *const fn () void, points: []const Point, near: u32 = 10 };

fn pixels() void {
    G.glMatrixMode(0x1701);
    G.glLoadIdentity();
    G.glOrtho(0, size, 0, size, -1, 1);
    G.glMatrixMode(0x1700);
}

fn eye() void {
    G.glMatrixMode(0x1701);
    G.glLoadIdentity();
    G.glFrustum(-1, 1, -1, 1, 1, 100);
    G.glMatrixMode(0x1700);
}

fn quad(x0: f32, y0: f32, x1: f32, y1: f32, z: f32) void {
    G.glBegin(7);
    for ([4][2]f32{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 1 } }) |c| {
        coord2(c[0], c[1]);
        multi2(0x84C1, c[0], c[1]);
        vertex3(x0 + (x1 - x0) * c[0], y0 + (y1 - y0) * c[1], z);
    }
    G.glEnd();
}

// 2 x 2: red, green, blue, and white with alpha 1, 1, 1/2, 1
const four = [16]u8{ 255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 128, 255, 255, 255, 255 };

fn image(name: u32, internal: i32, w: i32, h: i32, data: []const u8) void {
    G.glBindTexture(0xDE1, name);
    parami(0xDE1, 0x2801, 0x2600);
    parami(0xDE1, 0x2800, 0x2600);
    G.glPixelStorei(0xCF5, 1);
    G.glTexImage2D(0xDE1, 0, internal, w, h, 0, 0x1908, 0x1401, @ptrCast(@constCast(data.ptr)));
}

fn shapes() void {
    pixels();
    color3(1, 0, 0);
    quad(10, 10, 50, 50, 0);
    G.glBegin(4);
    color3(1, 0, 0);
    vertex2(70, 10);
    color3(0, 1, 0);
    vertex2(120, 10);
    color3(0, 0, 1);
    vertex2(95, 60);
    G.glEnd();
    G.glShadeModel(0x1D00);
    G.glBegin(8);
    color3(1, 1, 0);
    vertex2(10, 70);
    vertex2(10, 110);
    color3(0, 1, 1);
    vertex2(40, 70);
    vertex2(40, 110);
    color3(1, 0, 1);
    vertex2(70, 70);
    vertex2(70, 110);
    G.glEnd();
}

fn depth() void {
    eye();
    G.glEnable(0xB71);
    color3(0, 1, 0);
    quad(-1, -1, 1, 1, -2);
    color3(1, 0, 0);
    quad(-3, -3, 3, 3, -4);
    G.glDepthFunc(0x204);
    color3(0, 0, 1);
    quad(-0.6, -0.6, 0.6, 0.6, -3);
}

fn clipped() void {
    eye();
    // a floor through the eye, far beyond the sides:
    color3(1, 1, 0);
    G.glBegin(7);
    vertex3(-50, -1, 10);
    vertex3(50, -1, 10);
    vertex3(50, -1, -90);
    vertex3(-50, -1, -90);
    G.glEnd();
    const plane = [4]f64{ 1, 0, 0, 0 };
    G.glClipPlane(0x3000, &plane);
    G.glEnable(0x3000);
    color3(0, 1, 1);
    quad(-1, 0.5, 1, 1.5, -2);
}

fn lit() void {
    eye();
    G.glEnable(0xB50);
    G.glEnable(0x4000);
    lightv(0x4000, 0x1203, &[4]f32{ 0, 0, 1, 0 });
    materialv(0x408, 0x1602, &[4]f32{ 0, 0.8, 0, 1 });
    normal3(0, 0, 1);
    quad(-1.5, -1, -0.5, 1, -2);
    materialv(0x404, 0x1202, &[4]f32{ 1, 0, 0, 1 });
    material(0x404, 0x1601, 10);
    quad(0.5, -1, 1.5, 1, -2);
    // away from the light:
    normal3(1, 0, 0);
    quad(-0.3, -1, 0.3, 1, -2);
}

fn materials() void {
    eye();
    G.glEnable(0xB50);
    G.glEnable(0x4000);
    lightv(0x4000, 0x1203, &[4]f32{ 0, 0, 1, 0 });
    normal3(0, 0, 1);
    G.glBegin(7);
    for ([_]f32{ -1.5, 0.5 }, [_][4]f32{ .{ 0, 0.8, 0, 1 }, .{ 0.8, 0, 0, 1 } }) |x, m| {
        materialv(0x408, 0x1602, &m);
        for ([_][2]f32{ .{ 0, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ 0, 1 } }) |q| vertex3(x + q[0], q[1], -2);
    }
    G.glEnd();
}

fn environments() void {
    pixels();
    image(1, 4, 2, 2, &four);
    G.glEnable(0xDE1);
    const modes = [_]i32{ 0x2100, 0x1E01, 0x2101, 0xBE2 };
    envv(0x2300, 0x2201, &[4]f32{ 1, 1, 0, 1 });
    for (modes, 0..) |m, i| {
        envi(0x2300, 0x2200, m);
        color3(0.5, 0.5, 0.5);
        const x: f32 = @floatFromInt(i * 32);
        quad(x, 0, x + 32, 32, 0);
    }
    // interpolated by the constant's alpha, then twice as bright:
    envi(0x2300, 0x2200, 0x8570);
    envi(0x2300, 0x8571, 0x8575);
    envv(0x2300, 0x2201, &[4]f32{ 0, 0, 0, 0.25 });
    quad(0, 64, 32, 96, 0);
    envi(0x2300, 0x8571, 0x2100);
    envi(0x2300, 0x8581, 0x8577);
    fun("glTexEnvf", &.{ u32, u32, F })(0x2300, 0x8573, 2);
    color3(0.25, 0.25, 0.25);
    quad(32, 64, 64, 96, 0);
}

fn units() void {
    pixels();
    image(1, 4, 2, 2, &four);
    G.glEnable(0xDE1);
    envi(0x2300, 0x2200, 0x1E01);
    G.glActiveTexture(0x84C1);
    image(2, 0x1909, 2, 1, &[8]u8{ 255, 255, 255, 255, 128, 128, 128, 255 });
    G.glEnable(0xDE1);
    quad(0, 0, 64, 64, 0);
    G.glMatrixMode(0x1702);
    translate(0.5, 0, 0);
    G.glMatrixMode(0x1700);
    quad(64, 0, 128, 64, 0);
}

fn projected() void {
    pixels();
    image(1, 4, 2, 2, &four);
    G.glEnable(0xDE1);
    envi(0x2300, 0x2200, 0x1E01);
    G.glBegin(7);
    for ([4][2]f32{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 1 } }) |c| {
        coord4(c[0] * 4, c[1] * 4, 0, 4);
        vertex2(c[0] * 64, c[1] * 64);
    }
    G.glEnd();
    coord2(0, 0);
    G.glEnable(0xC60);
    G.glEnable(0xC61);
    geni(0x2000, 0x2500, 0x2401);
    geni(0x2001, 0x2500, 0x2401);
    genv(0x2000, 0x2501, &[4]f32{ 1.0 / 64.0, 0, 0, 0 });
    genv(0x2001, 0x2501, &[4]f32{ 0, 1.0 / 64.0, 0, 0 });
    rect(64, 64, 128, 128);
}

fn volumes() void {
    pixels();
    const colors = [_][3]u8{ .{ 255, 0, 0 }, .{ 0, 255, 0 }, .{ 0, 0, 255 }, .{ 255, 255, 255 } };
    var data: [4 * 4 * 4 * 3]u8 = undefined;
    for (0..64) |i| data[i * 3 ..][0..3].* = colors[i / 16];
    G.glPixelStorei(0xCF5, 1);
    G.glBindTexture(0x806F, 31);
    for ([_]u32{ 0x2800, 0x2801 }) |x| parami(0x806F, x, 0x2600);
    G.glTexImage3D(0x806F, 0, 0x1907, 4, 4, 4, 0, 0x1907, 0x1401, &data);
    // The second slice's right half turns yellow:
    for (0..8) |i| data[i * 3 ..][0..3].* = .{ 255, 255, 0 };
    G.glTexSubImage3D(0x806F, 0, 2, 0, 1, 2, 4, 1, 0x1907, 0x1401, &data);
    G.glEnable(0x806F);
    color3(1, 1, 1);
    for ([_]f32{ 0.125, 0.375, 0.625, 0.875, 1.125 }, 0..) |r, i| volumeQuad(@floatFromInt(i * 24), 0, r);
    for ([_]u32{ 0x2800, 0x2801 }) |x| parami(0x806F, x, 0x2601);
    for ([_]f32{ 0.125, 0.75, 1 }, 0..) |r, i| volumeQuad(@floatFromInt(i * 24), 64, r);
    G.glDisable(0x806F);
    G.glPixelStorei(0xCF5, 4);
}

fn volumeQuad(x: f32, y: f32, r: f32) void {
    G.glBegin(7);
    for ([_][2]f32{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 1 } }) |p| {
        coord4(p[0], p[1], r, 1);
        vertex2(x + p[0] * 24, y + p[1] * 48);
    }
    G.glEnd();
}

fn blending() void {
    pixels();
    color3(0, 0, 1);
    quad(0, 0, 128, 128, 0);
    G.glEnable(0xBE2);
    G.glBlendFunc(0x302, 0x303);
    color4b(255, 0, 0, 128);
    quad(10, 10, 50, 50, 0);
    G.glBlendFunc(1, 1);
    G.glBlendEquation(0x800B);
    color3(0, 0, 0.5);
    quad(60, 10, 100, 50, 0);
    G.glBlendEquation(0x8007);
    color3(1, 1, 0.25);
    quad(10, 60, 50, 100, 0);
    G.glDisable(0xBE2);
    G.glColorMask(0, 1, 0, 0);
    color3(1, 1, 1);
    quad(60, 60, 100, 100, 0);
}

fn stencil() void {
    pixels();
    G.glEnable(0xB90);
    G.glStencilFunc(0x207, 1, 255);
    G.glStencilOp(0x1E00, 0x1E00, 0x1E01);
    G.glColorMask(0, 0, 0, 0);
    quad(30, 30, 90, 90, 0);
    G.glColorMask(1, 1, 1, 1);
    G.glStencilFunc(0x202, 1, 255);
    G.glStencilOp(0x1E00, 0x1E00, 0x1E00);
    color3(0, 1, 0);
    quad(0, 0, 128, 128, 0);
    G.glEnable(0xC11);
    G.glScissor(50, 50, 20, 20);
    G.glClearColor(1, 0, 0, 1);
    G.glClear(0x4000);
}

fn foggy() void {
    eye();
    G.glEnable(0xB60);
    fogi(0xB65, 0x2601);
    fogf(0xB63, 0);
    fogf(0xB64, 8);
    fogv(0xB66, &[4]f32{ 0, 0, 1, 1 });
    color3(1, 0, 0);
    quad(-1.5, -1, -0.5, 1, -2);
    quad(1, -2, 4, 2, -6);
}

fn listed() void {
    pixels();
    G.glNewList(5, 0x1300);
    color3(1, 0, 0);
    quad(0, 0, 10, 10, 0);
    translate(20, 0, 0);
    G.glEndList();
    G.glPushMatrix();
    for (0..3) |_| G.glCallList(5);
    G.glPopMatrix();
    const Vertex = extern struct { c: [4]u8, x: i16, y: i16 };
    const v = [4]Vertex{ .{ .c = .{ 0, 255, 0, 255 }, .x = 10, .y = 60 }, .{ .c = .{ 0, 255, 0, 255 }, .x = 60, .y = 60 }, .{ .c = .{ 0, 255, 0, 255 }, .x = 60, .y = 100 }, .{ .c = .{ 0, 255, 0, 255 }, .x = 10, .y = 100 } };
    var name: [1]u32 = undefined;
    G.glGenBuffers(1, &name);
    G.glBindBuffer(0x8892, name[0]);
    G.glBufferData(0x8892, @sizeOf(@TypeOf(v)), @constCast(&v), 0x88E4);
    G.glEnableClientState(0x8074);
    G.glEnableClientState(0x8076);
    G.glVertexPointer(2, 0x1402, 8, @ptrFromInt(4));
    G.glColorPointer(4, 0x1401, 8, null);
    G.glDrawElements(4, 6, 0x1401, @constCast(&[6]u8{ 0, 1, 2, 0, 2, 3 }));
    G.glPushAttrib(0xFFFFF);
    color3(0, 0, 1);
    G.glDisable(0xDE1);
    G.glDisableClientState(0x8076);
    translate(60, 0, 0);
    G.glDrawArrays(6, 0, 4);
    G.glPopAttrib();
    G.glBindBuffer(0x8892, 0);
    G.glDeleteBuffers(1, &name);
}

fn copied() void {
    pixels();
    color3(1, 0, 0);
    rect(0, 0, 16, 16);
    color3(0, 1, 0);
    rect(16, 0, 32, 16);
    G.glBindTexture(0xDE1, 3);
    parami(0xDE1, 0x2801, 0x2600);
    parami(0xDE1, 0x2800, 0x2600);
    G.glCopyTexImage2D(0xDE1, 0, 0x1907, 0, 0, 32, 32, 0);
    G.glTexSubImage2D(0xDE1, 0, 0, 16, 1, 1, 0x1907, 0x8363, @constCast(&[2]u8{ 0x1F, 0 }));
    G.glEnable(0xDE1);
    envi(0x2300, 0x2200, 0x1E01);
    quad(64, 64, 128, 128, 0);
    G.glDisable(0xDE1);
    color3(1, 1, 0);
    position(64, 8);
    G.glPixelStorei(0xCF5, 1);
    G.glBitmap(8, 8, 0, 0, 10, 0, &[8]u8{ 0xF0, 0xF0, 0xF0, 0xF0, 0xF0, 0xF0, 0xF0, 0xF0 });
    G.glPixelZoom(4, 4);
    G.glDrawPixels(2, 2, 0x1908, 0x1401, @constCast(&four));
}

fn lines() void {
    pixels();
    color3(1, 1, 1);
    G.glBegin(1);
    vertex2(4, 20.5);
    vertex2(120, 20.5);
    G.glEnd();
    G.glLineWidth(6);
    G.glBegin(3);
    vertex2(20, 40);
    vertex2(20, 100);
    vertex2(100, 100);
    G.glEnd();
    G.glPointSize(12);
    color3(1, 0, 0);
    G.glBegin(0);
    vertex2(64, 64);
    G.glEnd();
    G.glLineWidth(1);
    G.glPolygonMode(0x408, 0x1B01);
    color3(0, 1, 0);
    quad(80.5, 30.5, 110.5, 60.5, 0);
}

const scenes = [_]Scene{
    .{ .name = "shapes", .draw = shapes, .points = &.{ .{ 30, 30, 0xFF0000 }, .{ 30, 90, 0x00FFFF }, .{ 60, 90, 0xFF00FF }, .{ 95, 26, 0x575751 }, .{ 5, 5, 0 } } },
    .{ .name = "depth", .draw = depth, .points = &.{ .{ 40, 64, 0x00FF00 }, .{ 64, 64, 0x0000FF }, .{ 20, 20, 0xFF0000 } } },
    .{ .name = "clipping", .draw = clipped, .points = &.{ .{ 5, 5, 0xFFFF00 }, .{ 64, 60, 0xFFFF00 }, .{ 40, 100, 0 }, .{ 80, 100, 0x00FFFF } } },
    // ambient 0.2 and diffuse 1, of 0.8 green:
    .{ .name = "light", .draw = lit, .points = &.{ .{ 30, 64, 0x00F500 }, .{ 100, 64, 0xFFF500 }, .{ 64, 64, 0x002900 } }, .near = 14 },
    .{ .name = "materials", .draw = materials, .points = &.{ .{ 30, 64, 0x00F500 }, .{ 100, 64, 0xF50000 } }, .near = 14 },
    .{ .name = "environments", .draw = environments, .points = &.{ .{ 8, 8, 0x800000 }, .{ 24, 24, 0x808080 }, .{ 40, 8, 0xFF0000 }, .{ 72, 24, 0x4040C0 }, .{ 104, 8, 0xFF8080 }, .{ 104, 24, 0x808000 }, .{ 8, 72, 0x9F6060 }, .{ 40, 72, 0x800000 } }, .near = 3 },
    .{ .name = "two units", .draw = units, .points = &.{ .{ 16, 16, 0xFF0000 }, .{ 48, 16, 0x008000 }, .{ 80, 16, 0x800000 }, .{ 112, 16, 0x00FF00 }, .{ 112, 48, 0xFFFFFF } } },
    .{ .name = "coordinates", .draw = projected, .points = &.{ .{ 16, 16, 0xFF0000 }, .{ 48, 16, 0x00FF00 }, .{ 48, 48, 0xFFFFFF }, .{ 80, 80, 0xFF0000 }, .{ 112, 112, 0xFFFFFF } } },
    .{ .name = "volumes", .draw = volumes, .points = &.{ .{ 12, 20, 0xFF0000 }, .{ 28, 20, 0x00FF00 }, .{ 44, 20, 0xFFFF00 }, .{ 60, 20, 0x0000FF }, .{ 84, 20, 0xFFFFFF }, .{ 108, 20, 0xFF0000 }, .{ 12, 80, 0xFF0000 }, .{ 36, 80, 0x8080FF }, .{ 60, 80, 0xFF8080 } } },
    .{ .name = "blending", .draw = blending, .points = &.{ .{ 30, 30, 0x80007F }, .{ 80, 30, 0x00007F }, .{ 30, 80, 0x000040 }, .{ 80, 80, 0x00FFFF }, .{ 5, 5, 0x0000FF } } },
    .{ .name = "stencil", .draw = stencil, .points = &.{ .{ 40, 40, 0x00FF00 }, .{ 60, 60, 0xFF0000 }, .{ 10, 10, 0 } } },
    .{ .name = "fog", .draw = foggy, .points = &.{ .{ 30, 64, 0xBF0040 }, .{ 90, 64, 0x4000BF } } },
    .{ .name = "lists and arrays", .draw = listed, .points = &.{ .{ 5, 5, 0xFF0000 }, .{ 25, 5, 0xFF0000 }, .{ 45, 5, 0xFF0000 }, .{ 15, 5, 0 }, .{ 30, 80, 0x00FF00 }, .{ 90, 80, 0x0000FF } } },
    .{ .name = "copies", .draw = copied, .points = &.{ .{ 80, 80, 0xFF0000 }, .{ 110, 80, 0x00FF00 }, .{ 65, 97, 0x0000FF }, .{ 66, 12, 0xFFFF00 }, .{ 70, 12, 0 }, .{ 76, 10, 0xFF0000 }, .{ 80, 14, 0xFFFFFF } } },
    .{ .name = "lines", .draw = lines, .points = &.{ .{ 60, 20, 0xFFFFFF }, .{ 18, 70, 0xFFFFFF }, .{ 60, 102, 0xFFFFFF }, .{ 64, 64, 0xFF0000 }, .{ 95, 45, 0 } } },
};

fn differs(x: u32, y: u32, near: u32) bool {
    inline for (.{ 0, 8, 16 }) |k| {
        const p = x >> k & 255;
        const q = y >> k & 255;
        if (@max(p, q) - @min(p, q) > near) return true;
    }
    return false;
}

const heap = 32 << 20;
var memory: ?[*]align(4096) u8 = null;

pub fn run(card: *const gpu.Gpu) !u32 {
    if (memory == null) memory = report.allocPages(heap / 4096) orelse return error.OutOfMemory;
    var fixed = std.heap.FixedBufferAllocator.init(memory.?[0..heap]);
    const a = fixed.allocator();
    const client = card.open(card.ctx);
    defer card.close(card.ctx, client);
    var bad: u32 = 0;
    var pictures: [2][]u32 = undefined;
    for (&pictures) |*p| p.* = try a.alloc(u32, size * size);
    const mark = fixed.end_index;
    for (&scenes) |*s| {
        var ok = true;
        for (pictures, [2][]const u8{ "CPU", "GPU" }, 0..) |p, by, i| {
            fixed.end_index = mark;
            const shared = try a.create(context.Shared);
            shared.* = .{};
            const c = try a.create(context.Context);
            c.* = .init(a, shared);
            var b = Card.init(a, card, client);
            if (i == 1) c.r.gpu = b.hook();
            try c.resize(size, size);
            libs.api.current = c;
            G.glClear(0x4500);
            s.draw();
            const e = G.glGetError();
            if (e != 0) {
                report.print("  {s}: error {x}\n", .{ s.name, e });
                ok = false;
            }
            c.finish();
            if (i == 1 and c.r.refused != 0) report.print("  {s}: in part by the CPU\n", .{s.name});
            for (0..size) |y| @memcpy(p[y * size ..][0..size], c.rowOf(@intCast(size - 1 - y))[0..size]);
            for (s.points) |q| {
                const v = p[(size - 1 - q[1]) * size + q[0]];
                if (!differs(v, q[2], s.near)) continue;
                report.print("  {s} by the {s}: ({d}, {d}) is {x:0>6}, not {x:0>6}\n", .{ s.name, by, q[0], q[1], v & 0xFFFFFF, q[2] });
                ok = false;
            }
            c.deinit();
            b.deinit();
        }
        var n: u32 = 0;
        for (pictures[0], pictures[1]) |x, y| n += @intFromBool(differs(x, y, 10));
        if (n > size * size / 40) ok = false;
        report.print("{s} OpenGL {s}: {d} pixels differ\n", .{ if (ok) "ok  " else "FAIL", s.name, n });
        if (ok) continue;
        bad += 1;
        var by_cpu: [64]u8 = undefined;
        report.picture(std.fmt.bufPrint(&by_cpu, "{s} CPU", .{s.name}) catch "CPU", size, size, pictures[0]);
        report.picture(s.name, size, size, pictures[1]);
    }
    libs.api.current = null;
    return bad;
}
