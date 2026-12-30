// GDIPLUS.ZDL: GDI+'s flat API (gdiplus.dll's), drawn with its own
// anti-aliased filler onto DCs (GDI.ZDL's pictures) and bitmaps.
// In gdiplus/: geometry, filling, painting, pens, regions, graphics,
// images, text. One copy per program.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const T = zdos.gdiplus_api;
const Api = T.Api;
pub const geom = @import("gdiplus/geom.zig");
pub const paint = @import("gdiplus/paint.zig");
pub const stroke = @import("gdiplus/stroke.zig");
pub const region = @import("gdiplus/region.zig");
pub const image = @import("gdiplus/image.zig");
const graphics = @import("gdiplus/graphics.zig");
const bitmaps = @import("gdiplus/bitmaps.zig");
const text = @import("gdiplus/text.zig");
const metafile = @import("gdiplus/metafile.zig");

comptime {
    _ = zdos;
    zdos.win32.checkExports(Api, @embedFile("gdiplus/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 1, 0 };
pub const zdos_optimize = .fast;

pub const cc = zdos.win32.cc;
pub const a = zdos.allocator;
pub const Status = T.Status;
pub const P = T.P;
pub const PP = T.PP;
pub const PointF = T.PointF;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(100000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| {
        const M = for (.{ @This(), graphics, bitmaps, text, metafile }) |m| {
            if (@hasDecl(m, f.name)) break m;
        } else @compileError("no " ++ f.name);
        @field(t, f.name) = &@field(M, f.name);
    }
    break :blk t;
};

// HELPERS

pub fn status(e: anyerror) Status {
    return switch (e) {
        error.OutOfMemory => T.OutOfMemory,
        error.InvalidParameter => T.InvalidParameter,
        error.WrongState => T.WrongState,
        error.UnknownImageFormat => T.UnknownImageFormat,
        error.FileNotFound => T.FileNotFound,
        error.NotImplemented => T.NotImplemented,
        error.InsufficientBuffer => T.InsufficientBuffer,
        error.FontFamilyNotFound => T.FontFamilyNotFound,
        else => T.GenericError,
    };
}

pub fn of(comptime X: type, p: P) ?*X {
    return @ptrCast(@alignCast(p orelse return null));
}

pub fn ofConst(comptime X: type, p: T.CP) ?*const X {
    return @ptrCast(@alignCast(p orelse return null));
}

pub fn new(comptime X: type, v: X) !*X {
    const p = try a.create(X);
    p.* = v;
    return p;
}

pub fn give(out: PP, p: anytype) Status {
    (out orelse return T.InvalidParameter).* = @ptrCast(p);
    return T.Ok;
}

var gdi_lib: ?*const zdos.gdi_api.Api = null;
var user_lib: ?*const zdos.user_api.Api = null;
var kernel_lib: ?*const zdos.kernel_api.Api = null;

pub fn G() ?*const zdos.gdi_api.Api {
    if (gdi_lib == null) gdi_lib = zdos.library(zdos.gdi_api.Api, "GDI") catch null;
    return gdi_lib;
}

pub fn U() ?*const zdos.user_api.Api {
    if (user_lib == null) user_lib = zdos.library(zdos.user_api.Api, "USER") catch null;
    return user_lib;
}

pub fn K() ?*const zdos.kernel_api.Api {
    if (kernel_lib == null) kernel_lib = zdos.library(zdos.kernel_api.Api, "KERNEL") catch null;
    return kernel_lib;
}

pub fn points(p: ?[*]const PointF, n: i32) ?[]const PointF {
    if (n <= 0) return null;
    return (p orelse return null)[0..@intCast(n)];
}

// Integer points as float ones (a temporary copy)
pub fn pointsI(p: ?[*]const T.Point, n: i32) ?[]PointF {
    if (n <= 0) return null;
    const src = (p orelse return null)[0..@intCast(n)];
    const out = a.alloc(PointF, src.len) catch return null;
    for (src, out) |s, *o| o.* = .{ .X = @floatFromInt(s.X), .Y = @floatFromInt(s.Y) };
    return out;
}

// STARTUP AND MEMORY: one start per program, counted

var starts: u32 = 0;

pub fn GdiplusStartup(token: ?*usize, in: ?*const T.StartupInput, out: ?*T.StartupOutput) callconv(cc) Status {
    const i = in orelse return T.InvalidParameter;
    if (i.GdiplusVersion < 1 or i.GdiplusVersion > 3) return T.UnsupportedGdiplusVersion;
    // a program's own message loop does what the thread would:
    if (i.SuppressBackgroundThread != 0) {
        const o = out orelse return T.InvalidParameter;
        o.* = .{ .NotificationHook = &hook, .NotificationUnhook = &unhook };
    }
    starts += 1;
    if (token) |t| t.* = starts;
    return T.Ok;
}

fn hook(token: ?*usize) callconv(cc) Status {
    if (token) |t| t.* = 1;
    return T.Ok;
}

fn unhook(_: usize) callconv(cc) void {}

pub fn GdiplusShutdown(_: usize) callconv(cc) void {
    if (starts > 0) starts -= 1;
}

pub fn GdiplusNotificationHook(token: ?*usize) callconv(cc) Status {
    return hook(token);
}

pub fn GdiplusNotificationUnhook(t: usize) callconv(cc) void {
    unhook(t);
}

// The C++ classes' new and delete: a size word before the block
pub fn GdipAlloc(size: usize) callconv(cc) ?*anyopaque {
    const b = a.alignedAlloc(u8, 16, size + 16) catch return null;
    std.mem.writeInt(usize, b[0..@sizeOf(usize)], size + 16, .little);
    return b.ptr + 16;
}

pub fn GdipFree(p: ?*anyopaque) callconv(cc) void {
    const q: [*]align(16) u8 = @alignCast(@as([*]u8, @ptrCast(p orelse return)) - 16);
    const n = std.mem.readInt(usize, q[0..@sizeOf(usize)], .little);
    a.free(q[0..n]);
}

// MATRICES

const Matrix = geom.Matrix;

pub fn GdipCreateMatrix(out: PP) callconv(cc) Status {
    return give(out, new(Matrix, .{}) catch return T.OutOfMemory);
}

pub fn GdipCreateMatrix2(m11: f32, m12: f32, m21: f32, m22: f32, dx: f32, dy: f32, out: PP) callconv(cc) Status {
    return give(out, new(Matrix, .{ .m = .{ m11, m12, m21, m22, dx, dy } }) catch return T.OutOfMemory);
}

// The matrix taking rect to the parallelogram at pts (3 points)
pub fn GdipCreateMatrix3(r: ?*const T.RectF, pts: ?[*]const PointF, out: PP) callconv(cc) Status {
    const q = r orelse return T.InvalidParameter;
    const p = pts orelse return T.InvalidParameter;
    if (q.Width == 0 or q.Height == 0) return T.InvalidParameter;
    const sx = (p[1].X - p[0].X) / q.Width;
    const sy = (p[1].Y - p[0].Y) / q.Width;
    const tx = (p[2].X - p[0].X) / q.Height;
    const ty = (p[2].Y - p[0].Y) / q.Height;
    const m: Matrix = .{ .m = .{ sx, sy, tx, ty, p[0].X - q.X * sx - q.Y * tx, p[0].Y - q.X * sy - q.Y * ty } };
    return give(out, new(Matrix, m) catch return T.OutOfMemory);
}

pub fn GdipCreateMatrix3I(r: ?*const T.Rect, pts: ?[*]const T.Point, out: PP) callconv(cc) Status {
    const q = r orelse return T.InvalidParameter;
    const p = pts orelse return T.InvalidParameter;
    const rf: T.RectF = .{ .X = @floatFromInt(q.X), .Y = @floatFromInt(q.Y), .Width = @floatFromInt(q.Width), .Height = @floatFromInt(q.Height) };
    var pf: [3]PointF = undefined;
    for (0..3) |i| pf[i] = .{ .X = @floatFromInt(p[i].X), .Y = @floatFromInt(p[i].Y) };
    return GdipCreateMatrix3(&rf, &pf, out);
}

pub fn GdipCloneMatrix(m: P, out: PP) callconv(cc) Status {
    const x = of(Matrix, m) orelse return T.InvalidParameter;
    return give(out, new(Matrix, x.*) catch return T.OutOfMemory);
}

pub fn GdipDeleteMatrix(m: P) callconv(cc) Status {
    a.destroy(of(Matrix, m) orelse return T.InvalidParameter);
    return T.Ok;
}

pub fn GdipSetMatrixElements(m: P, m11: f32, m12: f32, m21: f32, m22: f32, dx: f32, dy: f32) callconv(cc) Status {
    (of(Matrix, m) orelse return T.InvalidParameter).m = .{ m11, m12, m21, m22, dx, dy };
    return T.Ok;
}

pub fn GdipGetMatrixElements(m: T.CP, out: ?[*]f32) callconv(cc) Status {
    const x = ofConst(Matrix, m) orelse return T.InvalidParameter;
    @memcpy((out orelse return T.InvalidParameter)[0..6], &x.m);
    return T.Ok;
}

pub fn GdipMultiplyMatrix(m: P, m2: P, order: i32) callconv(cc) Status {
    const x = of(Matrix, m) orelse return T.InvalidParameter;
    x.combine((of(Matrix, m2) orelse return T.InvalidParameter).*, order);
    return T.Ok;
}

pub fn GdipTranslateMatrix(m: P, dx: f32, dy: f32, order: i32) callconv(cc) Status {
    (of(Matrix, m) orelse return T.InvalidParameter).combine(Matrix.translation(dx, dy), order);
    return T.Ok;
}

pub fn GdipScaleMatrix(m: P, sx: f32, sy: f32, order: i32) callconv(cc) Status {
    (of(Matrix, m) orelse return T.InvalidParameter).combine(Matrix.scaling(sx, sy), order);
    return T.Ok;
}

pub fn GdipRotateMatrix(m: P, deg: f32, order: i32) callconv(cc) Status {
    (of(Matrix, m) orelse return T.InvalidParameter).combine(Matrix.rotation(deg), order);
    return T.Ok;
}

pub fn GdipShearMatrix(m: P, sx: f32, sy: f32, order: i32) callconv(cc) Status {
    (of(Matrix, m) orelse return T.InvalidParameter).combine(Matrix.shearing(sx, sy), order);
    return T.Ok;
}

pub fn GdipInvertMatrix(m: P) callconv(cc) Status {
    const x = of(Matrix, m) orelse return T.InvalidParameter;
    x.* = x.invert() orelse return T.InvalidParameter;
    return T.Ok;
}

pub fn GdipTransformMatrixPoints(m: P, pts: ?[*]PointF, n: i32) callconv(cc) Status {
    const x = of(Matrix, m) orelse return T.InvalidParameter;
    if (n <= 0) return T.InvalidParameter;
    for ((pts orelse return T.InvalidParameter)[0..@intCast(n)]) |*p| p.* = x.apply(p.*);
    return T.Ok;
}

pub fn GdipTransformMatrixPointsI(m: P, pts: ?[*]T.Point, n: i32) callconv(cc) Status {
    const x = of(Matrix, m) orelse return T.InvalidParameter;
    if (n <= 0) return T.InvalidParameter;
    for ((pts orelse return T.InvalidParameter)[0..@intCast(n)]) |*p| {
        const q = x.apply(.{ .X = @floatFromInt(p.X), .Y = @floatFromInt(p.Y) });
        p.* = .{ .X = @intFromFloat(@round(q.X)), .Y = @intFromFloat(@round(q.Y)) };
    }
    return T.Ok;
}

pub fn GdipVectorTransformMatrixPoints(m: P, pts: ?[*]PointF, n: i32) callconv(cc) Status {
    const x = of(Matrix, m) orelse return T.InvalidParameter;
    if (n <= 0) return T.InvalidParameter;
    for ((pts orelse return T.InvalidParameter)[0..@intCast(n)]) |*p| p.* = x.applyVector(p.*);
    return T.Ok;
}

pub fn GdipVectorTransformMatrixPointsI(m: P, pts: ?[*]T.Point, n: i32) callconv(cc) Status {
    const x = of(Matrix, m) orelse return T.InvalidParameter;
    if (n <= 0) return T.InvalidParameter;
    for ((pts orelse return T.InvalidParameter)[0..@intCast(n)]) |*p| {
        const q = x.applyVector(.{ .X = @floatFromInt(p.X), .Y = @floatFromInt(p.Y) });
        p.* = .{ .X = @intFromFloat(@round(q.X)), .Y = @intFromFloat(@round(q.Y)) };
    }
    return T.Ok;
}

pub fn GdipIsMatrixInvertible(m: T.CP, out: ?*i32) callconv(cc) Status {
    const x = ofConst(Matrix, m) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = @intFromBool(x.invert() != null);
    return T.Ok;
}

pub fn GdipIsMatrixIdentity(m: T.CP, out: ?*i32) callconv(cc) Status {
    const x = ofConst(Matrix, m) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = @intFromBool(x.isIdentity());
    return T.Ok;
}

pub fn GdipIsMatrixEqual(m: T.CP, m2: T.CP, out: ?*i32) callconv(cc) Status {
    const x = ofConst(Matrix, m) orelse return T.InvalidParameter;
    const y = ofConst(Matrix, m2) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = @intFromBool(std.mem.eql(f32, &x.m, &y.m));
    return T.Ok;
}

// PATHS

const Path = geom.Path;

pub fn GdipCreatePath(fill: i32, out: PP) callconv(cc) Status {
    return give(out, new(Path, .{ .winding = fill == 1 }) catch return T.OutOfMemory);
}

// Points and their types (PathPointType)
pub fn GdipCreatePath2(pts: ?[*]const PointF, types: ?[*]const u8, n: i32, fill: i32, out: PP) callconv(cc) Status {
    if (n < 0) return T.InvalidParameter;
    const p = new(Path, .{ .winding = fill == 1 }) catch return T.OutOfMemory;
    if (n > 0) {
        const ps = (pts orelse return T.InvalidParameter)[0..@intCast(n)];
        const ts = (types orelse return T.InvalidParameter)[0..@intCast(n)];
        p.points.appendSlice(a, ps) catch return T.OutOfMemory;
        p.types.appendSlice(a, ts) catch return T.OutOfMemory;
        p.new_figure = ts[ts.len - 1] & geom.pt_close != 0;
    }
    return give(out, p);
}

pub fn GdipCreatePath2I(pts: ?[*]const T.Point, types: ?[*]const u8, n: i32, fill: i32, out: PP) callconv(cc) Status {
    const f = pointsI(pts, n) orelse return GdipCreatePath(fill, out);
    defer a.free(f);
    return GdipCreatePath2(f.ptr, types, n, fill, out);
}

pub fn GdipClonePath(p: P, out: PP) callconv(cc) Status {
    const x = of(Path, p) orelse return T.InvalidParameter;
    return give(out, new(Path, x.clone() catch return T.OutOfMemory) catch return T.OutOfMemory);
}

pub fn GdipDeletePath(p: P) callconv(cc) Status {
    const x = of(Path, p) orelse return T.InvalidParameter;
    x.deinit();
    a.destroy(x);
    return T.Ok;
}

pub fn GdipResetPath(p: P) callconv(cc) Status {
    (of(Path, p) orelse return T.InvalidParameter).reset();
    return T.Ok;
}

pub fn GdipGetPointCount(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intCast((of(Path, p) orelse return T.InvalidParameter).points.items.len);
    return T.Ok;
}

pub fn GdipGetPathTypes(p: P, out: ?[*]u8, n: i32) callconv(cc) Status {
    const x = of(Path, p) orelse return T.InvalidParameter;
    if (n < x.types.items.len) return T.InsufficientBuffer;
    @memcpy((out orelse return T.InvalidParameter)[0..x.types.items.len], x.types.items);
    return T.Ok;
}

pub fn GdipGetPathPoints(p: P, out: ?[*]PointF, n: i32) callconv(cc) Status {
    const x = of(Path, p) orelse return T.InvalidParameter;
    if (n < x.points.items.len) return T.InsufficientBuffer;
    @memcpy((out orelse return T.InvalidParameter)[0..x.points.items.len], x.points.items);
    return T.Ok;
}

pub fn GdipGetPathPointsI(p: P, out: ?[*]T.Point, n: i32) callconv(cc) Status {
    const x = of(Path, p) orelse return T.InvalidParameter;
    if (n < x.points.items.len) return T.InsufficientBuffer;
    const o = out orelse return T.InvalidParameter;
    for (x.points.items, 0..) |q, i| o[i] = .{ .X = @intFromFloat(@round(q.X)), .Y = @intFromFloat(@round(q.Y)) };
    return T.Ok;
}

pub fn GdipGetPathData(p: P, out: ?*T.PathData) callconv(cc) Status {
    const x = of(Path, p) orelse return T.InvalidParameter;
    const d = out orelse return T.InvalidParameter;
    if (d.Count < x.points.items.len) return T.InsufficientBuffer;
    d.Count = @intCast(x.points.items.len);
    if (d.Points) |q| @memcpy(q[0..x.points.items.len], x.points.items);
    if (d.Types) |q| @memcpy(q[0..x.types.items.len], x.types.items);
    return T.Ok;
}

pub fn GdipGetPathFillMode(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intFromBool((of(Path, p) orelse return T.InvalidParameter).winding);
    return T.Ok;
}

pub fn GdipSetPathFillMode(p: P, fill: i32) callconv(cc) Status {
    (of(Path, p) orelse return T.InvalidParameter).winding = fill == 1;
    return T.Ok;
}

pub fn GdipGetPathLastPoint(p: P, out: ?*PointF) callconv(cc) Status {
    const x = of(Path, p) orelse return T.InvalidParameter;
    if (x.points.items.len == 0) return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = x.points.items[x.points.items.len - 1];
    return T.Ok;
}

pub fn GdipStartPathFigure(p: P) callconv(cc) Status {
    (of(Path, p) orelse return T.InvalidParameter).startFigure();
    return T.Ok;
}

pub fn GdipClosePathFigure(p: P) callconv(cc) Status {
    (of(Path, p) orelse return T.InvalidParameter).closeFigure();
    return T.Ok;
}

pub fn GdipClosePathFigures(p: P) callconv(cc) Status {
    (of(Path, p) orelse return T.InvalidParameter).closeAll();
    return T.Ok;
}

pub fn GdipSetPathMarker(p: P) callconv(cc) Status {
    const x = of(Path, p) orelse return T.InvalidParameter;
    if (x.types.items.len > 0) x.types.items[x.types.items.len - 1] |= geom.pt_marker;
    return T.Ok;
}

pub fn GdipClearPathMarkers(p: P) callconv(cc) Status {
    for ((of(Path, p) orelse return T.InvalidParameter).types.items) |*t| t.* &= ~geom.pt_marker;
    return T.Ok;
}

pub fn GdipReversePath(p: P) callconv(cc) Status {
    (of(Path, p) orelse return T.InvalidParameter).reverse();
    return T.Ok;
}

fn added(r: anyerror!void) Status {
    r catch |e| return status(e);
    return T.Ok;
}

pub fn GdipAddPathLine(p: P, x1: f32, y1: f32, x2: f32, y2: f32) callconv(cc) Status {
    const x = of(Path, p) orelse return T.InvalidParameter;
    return added(x.addLines(&.{ .{ .X = x1, .Y = y1 }, .{ .X = x2, .Y = y2 } }));
}

pub fn GdipAddPathLineI(p: P, x1: i32, y1: i32, x2: i32, y2: i32) callconv(cc) Status {
    return GdipAddPathLine(p, @floatFromInt(x1), @floatFromInt(y1), @floatFromInt(x2), @floatFromInt(y2));
}

pub fn GdipAddPathLine2(p: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    const x = of(Path, p) orelse return T.InvalidParameter;
    return added(x.addLines(points(pts, n) orelse return T.InvalidParameter));
}

pub fn GdipAddPathLine2I(p: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    const f = pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipAddPathLine2(p, f.ptr, n);
}

pub fn GdipAddPathArc(p: P, x: f32, y: f32, w: f32, h: f32, start: f32, sweep: f32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    return added(q.addArc(x, y, w, h, start, sweep));
}

pub fn GdipAddPathArcI(p: P, x: i32, y: i32, w: i32, h: i32, start: f32, sweep: f32) callconv(cc) Status {
    return GdipAddPathArc(p, @floatFromInt(x), @floatFromInt(y), @floatFromInt(w), @floatFromInt(h), start, sweep);
}

pub fn GdipAddPathBezier(p: P, x1: f32, y1: f32, x2: f32, y2: f32, x3: f32, y3: f32, x4: f32, y4: f32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    return added(q.addBeziers(&.{ .{ .X = x1, .Y = y1 }, .{ .X = x2, .Y = y2 }, .{ .X = x3, .Y = y3 }, .{ .X = x4, .Y = y4 } }));
}

pub fn GdipAddPathBezierI(p: P, x1: i32, y1: i32, x2: i32, y2: i32, x3: i32, y3: i32, x4: i32, y4: i32) callconv(cc) Status {
    return GdipAddPathBezier(p, @floatFromInt(x1), @floatFromInt(y1), @floatFromInt(x2), @floatFromInt(y2), @floatFromInt(x3), @floatFromInt(y3), @floatFromInt(x4), @floatFromInt(y4));
}

pub fn GdipAddPathBeziers(p: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    return added(q.addBeziers(points(pts, n) orelse return T.InvalidParameter));
}

pub fn GdipAddPathBeziersI(p: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    const f = pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipAddPathBeziers(p, f.ptr, n);
}

pub fn GdipAddPathCurve(p: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    return GdipAddPathCurve2(p, pts, n, 0.5);
}

pub fn GdipAddPathCurve2(p: P, pts: ?[*]const PointF, n: i32, tension: f32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    return added(q.addCurve(points(pts, n) orelse return T.InvalidParameter, tension, false));
}

pub fn GdipAddPathCurveI(p: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    return GdipAddPathCurve2I(p, pts, n, 0.5);
}

pub fn GdipAddPathCurve2I(p: P, pts: ?[*]const T.Point, n: i32, tension: f32) callconv(cc) Status {
    const f = pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipAddPathCurve2(p, f.ptr, n, tension);
}

// Segments offset.. of the curve through all the points
pub fn GdipAddPathCurve3(p: P, pts: ?[*]const PointF, n: i32, offset: i32, segs: i32, tension: f32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    const all = points(pts, n) orelse return T.InvalidParameter;
    if (offset < 0 or segs < 1 or offset + segs >= n) return T.InvalidParameter;
    return added(q.addCurvePart(all, @intCast(offset), @intCast(segs), tension));
}

pub fn GdipAddPathCurve3I(p: P, pts: ?[*]const T.Point, n: i32, offset: i32, segs: i32, tension: f32) callconv(cc) Status {
    const f = pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipAddPathCurve3(p, f.ptr, n, offset, segs, tension);
}

pub fn GdipAddPathClosedCurve(p: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    return GdipAddPathClosedCurve2(p, pts, n, 0.5);
}

pub fn GdipAddPathClosedCurve2(p: P, pts: ?[*]const PointF, n: i32, tension: f32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    return added(q.addCurve(points(pts, n) orelse return T.InvalidParameter, tension, true));
}

pub fn GdipAddPathClosedCurveI(p: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    return GdipAddPathClosedCurve2I(p, pts, n, 0.5);
}

pub fn GdipAddPathClosedCurve2I(p: P, pts: ?[*]const T.Point, n: i32, tension: f32) callconv(cc) Status {
    const f = pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipAddPathClosedCurve2(p, f.ptr, n, tension);
}

pub fn GdipAddPathRectangle(p: P, x: f32, y: f32, w: f32, h: f32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    return added(q.addRect(x, y, w, h));
}

pub fn GdipAddPathRectangleI(p: P, x: i32, y: i32, w: i32, h: i32) callconv(cc) Status {
    return GdipAddPathRectangle(p, @floatFromInt(x), @floatFromInt(y), @floatFromInt(w), @floatFromInt(h));
}

pub fn GdipAddPathRectangles(p: P, rs: ?[*]const T.RectF, n: i32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    if (n <= 0) return T.InvalidParameter;
    for ((rs orelse return T.InvalidParameter)[0..@intCast(n)]) |r| q.addRect(r.X, r.Y, r.Width, r.Height) catch return T.OutOfMemory;
    return T.Ok;
}

pub fn GdipAddPathRectanglesI(p: P, rs: ?[*]const T.Rect, n: i32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    if (n <= 0) return T.InvalidParameter;
    for ((rs orelse return T.InvalidParameter)[0..@intCast(n)]) |r| q.addRect(@floatFromInt(r.X), @floatFromInt(r.Y), @floatFromInt(r.Width), @floatFromInt(r.Height)) catch return T.OutOfMemory;
    return T.Ok;
}

pub fn GdipAddPathEllipse(p: P, x: f32, y: f32, w: f32, h: f32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    return added(q.addEllipse(x, y, w, h));
}

pub fn GdipAddPathEllipseI(p: P, x: i32, y: i32, w: i32, h: i32) callconv(cc) Status {
    return GdipAddPathEllipse(p, @floatFromInt(x), @floatFromInt(y), @floatFromInt(w), @floatFromInt(h));
}

pub fn GdipAddPathPie(p: P, x: f32, y: f32, w: f32, h: f32, start: f32, sweep: f32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    return added(q.addPie(x, y, w, h, start, sweep));
}

pub fn GdipAddPathPieI(p: P, x: i32, y: i32, w: i32, h: i32, start: f32, sweep: f32) callconv(cc) Status {
    return GdipAddPathPie(p, @floatFromInt(x), @floatFromInt(y), @floatFromInt(w), @floatFromInt(h), start, sweep);
}

pub fn GdipAddPathPolygon(p: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    return added(q.addPolygon(points(pts, n) orelse return T.InvalidParameter));
}

pub fn GdipAddPathPolygonI(p: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    const f = pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipAddPathPolygon(p, f.ptr, n);
}

pub fn GdipAddPathPath(p: P, other: P, connect: i32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    return added(q.addPath(of(Path, other) orelse return T.InvalidParameter, connect != 0));
}

// Text outlines: no glyph outlines here
pub fn GdipAddPathString(_: P, _: T.WS, _: i32, _: P, _: i32, _: f32, _: ?*const T.RectF, _: P) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipAddPathStringI(_: P, _: T.WS, _: i32, _: P, _: i32, _: f32, _: ?*const T.Rect, _: P) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipTransformPath(p: P, m: P) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    if (of(Matrix, m)) |x| q.transform(x.*);
    return T.Ok;
}

// Béziers made lines, within flatness (world units)
pub fn GdipFlattenPath(p: P, m: P, flatness: f32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    const x: Matrix = if (of(Matrix, m)) |mm| mm.* else .{};
    var f = geom.flatten(q, x, if (flatness > 0) flatness else 0.25) catch return T.OutOfMemory;
    defer f.deinit();
    const winding = q.winding;
    q.reset();
    q.winding = winding;
    for (f.polys.items) |poly| {
        q.addLines(poly.pts.items) catch return T.OutOfMemory;
        if (poly.closed) q.closeFigure() else q.startFigure();
    }
    return T.Ok;
}

// The pen's outline as the path (winding)
pub fn GdipWidenPath(p: P, pen: P, m: P, flatness: f32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    const pn = of(stroke.Pen, pen) orelse return T.InvalidParameter;
    const x: Matrix = if (of(Matrix, m)) |mm| mm.* else .{};
    var f = geom.flatten(q, x, if (flatness > 0) flatness else 0.25) catch return T.OutOfMemory;
    defer f.deinit();
    var o = stroke.outline(&f, pn, 1) catch return T.OutOfMemory;
    defer stroke.free(&o);
    q.reset();
    q.winding = true;
    for (o.items) |poly| q.addPolygon(poly.items) catch return T.OutOfMemory;
    return T.Ok;
}

// Approximate: flattened through the matrix, overlaps kept
pub fn GdipWindingModeOutline(p: P, m: P, flatness: f32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    const s = GdipFlattenPath(p, m, flatness);
    if (s == T.Ok) q.winding = true;
    return s;
}

pub fn GdipWarpPath(p: P, _: P, _: ?[*]const PointF, _: i32, _: f32, _: f32, _: f32, _: f32, _: i32, _: f32) callconv(cc) Status {
    _ = of(Path, p) orelse return T.InvalidParameter;
    return T.NotImplemented;
}

pub fn GdipGetPathWorldBounds(p: P, out: ?*T.RectF, m: T.CP, pen: T.CP) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    const x: Matrix = if (ofConst(Matrix, m)) |mm| mm.* else .{};
    var r = q.bounds(x);
    if (ofConst(stroke.Pen, pen)) |pn| {
        const hw = pn.width / 2;
        r = .{ .X = r.X - hw, .Y = r.Y - hw, .Width = r.Width + 2 * hw, .Height = r.Height + 2 * hw };
    }
    (out orelse return T.InvalidParameter).* = r;
    return T.Ok;
}

pub fn GdipGetPathWorldBoundsI(p: P, out: ?*T.Rect, m: T.CP, pen: T.CP) callconv(cc) Status {
    var r: T.RectF = undefined;
    const s = GdipGetPathWorldBounds(p, &r, m, pen);
    if (s != T.Ok) return s;
    (out orelse return T.InvalidParameter).* = .{ .X = @intFromFloat(@floor(r.X)), .Y = @intFromFloat(@floor(r.Y)), .Width = @intFromFloat(@ceil(r.Width)), .Height = @intFromFloat(@ceil(r.Height)) };
    return T.Ok;
}

// A point's inside test: the region made of the path, a pixel there
pub fn GdipIsVisiblePathPoint(p: P, x: f32, y: f32, _: P, out: ?*i32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    var f = geom.flatten(q, .{}, 0.1) catch return T.OutOfMemory;
    defer f.deinit();
    (out orelse return T.InvalidParameter).* = @intFromBool(inside(&f, q.winding, x, y));
    return T.Ok;
}

pub fn GdipIsVisiblePathPointI(p: P, x: i32, y: i32, g: P, out: ?*i32) callconv(cc) Status {
    return GdipIsVisiblePathPoint(p, @floatFromInt(x), @floatFromInt(y), g, out);
}

pub fn inside(f: *const geom.Flat, winding: bool, x: f32, y: f32) bool {
    var w: i32 = 0;
    for (f.polys.items) |poly| {
        const pts = poly.pts.items;
        for (pts, 0..) |p0, i| {
            const p1 = pts[(i + 1) % pts.len];
            if ((p0.Y <= y) != (p1.Y <= y)) {
                const t = (y - p0.Y) / (p1.Y - p0.Y);
                if (p0.X + t * (p1.X - p0.X) > x) w += if (p1.Y > p0.Y) 1 else -1;
            }
        }
    }
    return if (winding) w != 0 else w & 1 != 0;
}

pub fn GdipIsOutlineVisiblePathPoint(p: P, x: f32, y: f32, pen: P, g: P, out: ?*i32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    const pn = of(stroke.Pen, pen) orelse return T.InvalidParameter;
    _ = g;
    var f = geom.flatten(q, .{}, 0.1) catch return T.OutOfMemory;
    defer f.deinit();
    var o = stroke.outline(&f, pn, 1) catch return T.OutOfMemory;
    defer stroke.free(&o);
    var of_ = stroke.asFlat(&o) catch return T.OutOfMemory;
    defer of_.deinit();
    (out orelse return T.InvalidParameter).* = @intFromBool(inside(&of_, true, x, y));
    return T.Ok;
}

pub fn GdipIsOutlineVisiblePathPointI(p: P, x: i32, y: i32, pen: P, g: P, out: ?*i32) callconv(cc) Status {
    return GdipIsOutlineVisiblePathPoint(p, @floatFromInt(x), @floatFromInt(y), pen, g, out);
}

// PATH ITERATORS: a copy of the path's points; subpaths end before
// a start, markers after a marked point, types inside the subpath

const Iter = struct {
    points: []PointF,
    types: []u8,
    subpath: usize = 0, // the next subpath's start
    marker: usize = 0, // the next marker run's start
    kind: usize = 0, // the next type run's start
    kind_end: usize = 0, // the current subpath's end
};

fn iterOf(p: P) ?*Iter {
    return of(Iter, p);
}

pub fn GdipCreatePathIter(out: PP, p: P) callconv(cc) Status {
    const o = out orelse return T.InvalidParameter;
    const src: []const PointF, const ts: []const u8 = if (of(Path, p)) |q| .{ q.points.items, q.types.items } else .{ &.{}, &.{} };
    const pts = a.dupe(PointF, src) catch return T.OutOfMemory;
    const tys = a.dupe(u8, ts) catch {
        a.free(pts);
        return T.OutOfMemory;
    };
    o.* = new(Iter, .{ .points = pts, .types = tys }) catch {
        a.free(pts);
        a.free(tys);
        return T.OutOfMemory;
    };
    return T.Ok;
}

pub fn GdipDeletePathIter(it: P) callconv(cc) Status {
    const x = iterOf(it) orelse return T.InvalidParameter;
    a.free(x.points);
    a.free(x.types);
    a.destroy(x);
    return T.Ok;
}

pub fn GdipPathIterGetCount(it: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intCast((iterOf(it) orelse return T.InvalidParameter).points.len);
    return T.Ok;
}

pub fn GdipPathIterGetSubpathCount(it: P, out: ?*i32) callconv(cc) Status {
    const x = iterOf(it) orelse return T.InvalidParameter;
    var n: i32 = 0;
    for (x.types) |t| n += @intFromBool(t & geom.pt_mask == geom.pt_start);
    (out orelse return T.InvalidParameter).* = n;
    return T.Ok;
}

pub fn GdipPathIterHasCurve(it: P, out: ?*i32) callconv(cc) Status {
    const x = iterOf(it) orelse return T.InvalidParameter;
    var any = false;
    for (x.types) |t| any = any or t & geom.pt_mask == geom.pt_bezier;
    (out orelse return T.InvalidParameter).* = @intFromBool(any);
    return T.Ok;
}

pub fn GdipPathIterIsValid(it: P, out: ?*i32) callconv(cc) Status {
    _ = iterOf(it) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = 1;
    return T.Ok;
}

pub fn GdipPathIterRewind(it: P) callconv(cc) Status {
    const x = iterOf(it) orelse return T.InvalidParameter;
    x.subpath = 0;
    x.marker = 0;
    x.kind = 0;
    x.kind_end = 0;
    return T.Ok;
}

// The next subpath's first and last index (none: count 0)
pub fn GdipPathIterNextSubpath(it: P, count: ?*i32, start: ?*i32, end: ?*i32, closed: ?*i32) callconv(cc) Status {
    const x = iterOf(it) orelse return T.InvalidParameter;
    const c = count orelse return T.InvalidParameter;
    const s = start orelse return T.InvalidParameter;
    const e = end orelse return T.InvalidParameter;
    const cl = closed orelse return T.InvalidParameter;
    const n = x.points.len;
    if (x.subpath >= n) {
        c.* = 0;
        s.* = 0;
        e.* = 0;
        cl.* = 1;
        return T.Ok;
    }
    const first = x.subpath;
    var i = first + 1;
    while (i < n and x.types[i] & geom.pt_mask != geom.pt_start) i += 1;
    x.subpath = i;
    x.kind = first;
    x.kind_end = i;
    s.* = @intCast(first);
    e.* = @intCast(i - 1);
    c.* = @intCast(i - first);
    cl.* = @intFromBool(x.types[i - 1] & geom.pt_close != 0);
    return T.Ok;
}

fn iterFill(x: *const Iter, path: P, first: i32, last: i32, n: i32) Status {
    const q = of(Path, path) orelse return T.InvalidParameter;
    q.reset();
    if (n <= 0) return T.Ok;
    const lo: usize = @intCast(first);
    const hi: usize = @intCast(last + 1);
    q.points.appendSlice(a, x.points[lo..hi]) catch return T.OutOfMemory;
    q.types.appendSlice(a, x.types[lo..hi]) catch return T.OutOfMemory;
    q.types.items[0] = q.types.items[0] & ~geom.pt_mask | geom.pt_start;
    q.new_figure = x.types[hi - 1] & geom.pt_close != 0;
    return T.Ok;
}

pub fn GdipPathIterNextSubpathPath(it: P, count: ?*i32, path: P, closed: ?*i32) callconv(cc) Status {
    const x = iterOf(it) orelse return T.InvalidParameter;
    _ = of(Path, path) orelse return T.InvalidParameter;
    var s: i32 = 0;
    var e: i32 = 0;
    const st = GdipPathIterNextSubpath(it, count, &s, &e, closed);
    if (st != T.Ok) return st;
    return iterFill(x, path, s, e, count.?.*);
}

// In the current subpath: the next run of one type (lines or
// Béziers), from the point before it
pub fn GdipPathIterNextPathType(it: P, count: ?*i32, kind: ?*u8, start: ?*i32, end: ?*i32) callconv(cc) Status {
    const x = iterOf(it) orelse return T.InvalidParameter;
    const c = count orelse return T.InvalidParameter;
    const k = kind orelse return T.InvalidParameter;
    const s = start orelse return T.InvalidParameter;
    const e = end orelse return T.InvalidParameter;
    c.* = 0;
    if (x.kind + 1 >= x.kind_end) return T.Ok;
    const t = x.types[x.kind + 1] & geom.pt_mask;
    var i = x.kind + 1;
    while (i + 1 < x.kind_end and x.types[i + 1] & geom.pt_mask == t) i += 1;
    k.* = t;
    s.* = @intCast(x.kind);
    e.* = @intCast(i);
    c.* = @intCast(i - x.kind + 1);
    x.kind = i;
    return T.Ok;
}

// The points up to the next marker (or the path's end)
pub fn GdipPathIterNextMarker(it: P, count: ?*i32, start: ?*i32, end: ?*i32) callconv(cc) Status {
    const x = iterOf(it) orelse return T.InvalidParameter;
    const c = count orelse return T.InvalidParameter;
    const s = start orelse return T.InvalidParameter;
    const e = end orelse return T.InvalidParameter;
    c.* = 0;
    const n = x.points.len;
    const from = x.marker;
    if (from >= n or n < 2) return T.Ok;
    var i = @max(from, 1);
    while (i + 1 < n and x.types[i] & geom.pt_marker == 0) i += 1;
    x.marker = i + 1;
    s.* = @intCast(from);
    e.* = @intCast(i);
    c.* = @intCast(i - from + 1);
    return T.Ok;
}

pub fn GdipPathIterNextMarkerPath(it: P, count: ?*i32, path: P) callconv(cc) Status {
    const x = iterOf(it) orelse return T.InvalidParameter;
    _ = of(Path, path) orelse return T.InvalidParameter;
    var s: i32 = 0;
    var e: i32 = 0;
    const st = GdipPathIterNextMarker(it, count, &s, &e);
    if (st != T.Ok) return st;
    return iterFill(x, path, s, e, count.?.*);
}

pub fn GdipPathIterCopyData(it: P, count: ?*i32, pts: ?[*]PointF, types: ?[*]u8, start: i32, end: i32) callconv(cc) Status {
    const x = iterOf(it) orelse return T.InvalidParameter;
    const c = count orelse return T.InvalidParameter;
    const op = pts orelse return T.InvalidParameter;
    const ot = types orelse return T.InvalidParameter;
    if (start < 0 or end < start or end >= x.points.len) {
        c.* = 0;
        return T.Ok;
    }
    const lo: usize = @intCast(start);
    const hi: usize = @intCast(end + 1);
    @memcpy(op[0 .. hi - lo], x.points[lo..hi]);
    @memcpy(ot[0 .. hi - lo], x.types[lo..hi]);
    c.* = @intCast(hi - lo);
    return T.Ok;
}

pub fn GdipPathIterEnumerate(it: P, count: ?*i32, pts: ?[*]PointF, types: ?[*]u8, n: i32) callconv(cc) Status {
    const x = iterOf(it) orelse return T.InvalidParameter;
    const last = @min(n, @as(i32, @intCast(x.points.len))) - 1;
    return GdipPathIterCopyData(it, count, pts, types, 0, last);
}

// BRUSHES

const Brush = paint.Brush;

fn newBrush(b: Brush, out: PP) Status {
    return give(out, new(Brush, b) catch return T.OutOfMemory);
}

pub fn GdipCreateSolidFill(c: T.ARGB, out: PP) callconv(cc) Status {
    return newBrush(.{ .kind = paint.solid, .color = c }, out);
}

pub fn GdipSetSolidFillColor(b: P, c: T.ARGB) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    x.color = c;
    return T.Ok;
}

pub fn GdipGetSolidFillColor(b: P, out: ?*T.ARGB) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Brush, b) orelse return T.InvalidParameter).color;
    return T.Ok;
}

pub fn GdipCloneBrush(b: P, out: PP) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    return newBrush(x.clone() catch return T.OutOfMemory, out);
}

pub fn GdipDeleteBrush(b: P) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    x.deinit();
    a.destroy(x);
    return T.Ok;
}

pub fn GdipGetBrushType(b: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Brush, b) orelse return T.InvalidParameter).kind;
    return T.Ok;
}

pub fn GdipCreateHatchBrush(style: i32, fore: T.ARGB, back: T.ARGB, out: PP) callconv(cc) Status {
    if (style < 0 or style > 52) return T.InvalidParameter;
    return newBrush(.{ .kind = paint.hatch, .style = style, .color = fore, .back = back }, out);
}

pub fn GdipGetHatchStyle(b: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Brush, b) orelse return T.InvalidParameter).style;
    return T.Ok;
}

pub fn GdipGetHatchForegroundColor(b: P, out: ?*T.ARGB) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Brush, b) orelse return T.InvalidParameter).color;
    return T.Ok;
}

pub fn GdipGetHatchBackgroundColor(b: P, out: ?*T.ARGB) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Brush, b) orelse return T.InvalidParameter).back;
    return T.Ok;
}

pub fn GdipCreateTexture(img: P, wrap: i32, out: PP) callconv(cc) Status {
    const i = of(image.Image, img) orelse return T.InvalidParameter;
    const pic = i.picture() catch return T.OutOfMemory;
    return newBrush(.{ .kind = paint.texture, .pic = pic, .wrap = wrap }, out);
}

// A part of the image (x, y, w, h)
pub fn GdipCreateTexture2(img: P, wrap: i32, x: f32, y: f32, w: f32, h: f32, out: PP) callconv(cc) Status {
    const i = of(image.Image, img) orelse return T.InvalidParameter;
    const part = image.cloneArea(i, @intFromFloat(x), @intFromFloat(y), @intFromFloat(w), @intFromFloat(h), 0) catch |e| return status(e);
    defer {
        part.deinit();
        a.destroy(part);
    }
    return GdipCreateTexture(part, wrap, out);
}

pub fn GdipCreateTexture2I(img: P, wrap: i32, x: i32, y: i32, w: i32, h: i32, out: PP) callconv(cc) Status {
    return GdipCreateTexture2(img, wrap, @floatFromInt(x), @floatFromInt(y), @floatFromInt(w), @floatFromInt(h), out);
}

pub fn GdipCreateTextureIA(img: P, _: P, x: f32, y: f32, w: f32, h: f32, out: PP) callconv(cc) Status {
    return GdipCreateTexture2(img, paint.wrap_tile, x, y, w, h, out);
}

pub fn GdipCreateTextureIAI(img: P, _: P, x: i32, y: i32, w: i32, h: i32, out: PP) callconv(cc) Status {
    return GdipCreateTexture2I(img, paint.wrap_tile, x, y, w, h, out);
}

pub fn GdipGetTextureImage(b: P, out: PP) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    const pic = x.pic orelse return T.InvalidParameter;
    const img = image.create(pic.width, pic.height, T.PixelFormat32bppPARGB) catch return T.OutOfMemory;
    var y: i32 = 0;
    while (y < pic.height) : (y += 1) {
        var i: i32 = 0;
        while (i < pic.width) : (i += 1) img.set(i, y, pic.px[@intCast(y * pic.width + i)]);
    }
    return give(out, img);
}

// The brush transforms (textures' and gradients'): brush to world

pub fn brushMatrix(b: P) ?*Matrix {
    return &(of(Brush, b) orelse return null).xform;
}

pub fn GdipSetTextureTransform(b: P, m: P) callconv(cc) Status {
    (brushMatrix(b) orelse return T.InvalidParameter).* = (of(Matrix, m) orelse return T.InvalidParameter).*;
    return T.Ok;
}

pub fn GdipGetTextureTransform(b: P, m: P) callconv(cc) Status {
    (of(Matrix, m) orelse return T.InvalidParameter).* = (brushMatrix(b) orelse return T.InvalidParameter).*;
    return T.Ok;
}

pub fn GdipResetTextureTransform(b: P) callconv(cc) Status {
    (brushMatrix(b) orelse return T.InvalidParameter).* = .{};
    return T.Ok;
}

pub fn GdipMultiplyTextureTransform(b: P, m: P, order: i32) callconv(cc) Status {
    (brushMatrix(b) orelse return T.InvalidParameter).combine((of(Matrix, m) orelse return T.InvalidParameter).*, order);
    return T.Ok;
}

pub fn GdipTranslateTextureTransform(b: P, dx: f32, dy: f32, order: i32) callconv(cc) Status {
    (brushMatrix(b) orelse return T.InvalidParameter).combine(Matrix.translation(dx, dy), order);
    return T.Ok;
}

pub fn GdipScaleTextureTransform(b: P, sx: f32, sy: f32, order: i32) callconv(cc) Status {
    (brushMatrix(b) orelse return T.InvalidParameter).combine(Matrix.scaling(sx, sy), order);
    return T.Ok;
}

pub fn GdipRotateTextureTransform(b: P, deg: f32, order: i32) callconv(cc) Status {
    (brushMatrix(b) orelse return T.InvalidParameter).combine(Matrix.rotation(deg), order);
    return T.Ok;
}

pub fn GdipSetTextureWrapMode(b: P, wrap: i32) callconv(cc) Status {
    (of(Brush, b) orelse return T.InvalidParameter).wrap = wrap;
    return T.Ok;
}

pub fn GdipGetTextureWrapMode(b: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Brush, b) orelse return T.InvalidParameter).wrap;
    return T.Ok;
}

// LINEAR GRADIENTS

fn lineBrush(grad: Matrix, r: T.RectF, c1: T.ARGB, c2: T.ARGB, wrap: i32, out: PP) Status {
    return newBrush(.{ .kind = paint.linear_gradient, .grad = grad, .rect = r, .colors = .{ c1, c2 }, .wrap = wrap }, out);
}

pub fn GdipCreateLineBrush(p1: ?*const PointF, p2: ?*const PointF, c1: T.ARGB, c2: T.ARGB, wrap: i32, out: PP) callconv(cc) Status {
    const q1 = p1 orelse return T.InvalidParameter;
    const q2 = p2 orelse return T.InvalidParameter;
    if (q1.X == q2.X and q1.Y == q2.Y) return T.OutOfMemory;
    const r: T.RectF = .{ .X = @min(q1.X, q2.X), .Y = @min(q1.Y, q2.Y), .Width = @abs(q2.X - q1.X), .Height = @abs(q2.Y - q1.Y) };
    return lineBrush(paint.lineGrad(q1.*, q2.*), r, c1, c2, wrap, out);
}

pub fn GdipCreateLineBrushI(p1: ?*const T.Point, p2: ?*const T.Point, c1: T.ARGB, c2: T.ARGB, wrap: i32, out: PP) callconv(cc) Status {
    const q1 = p1 orelse return T.InvalidParameter;
    const q2 = p2 orelse return T.InvalidParameter;
    const f1: PointF = .{ .X = @floatFromInt(q1.X), .Y = @floatFromInt(q1.Y) };
    const f2: PointF = .{ .X = @floatFromInt(q2.X), .Y = @floatFromInt(q2.Y) };
    return GdipCreateLineBrush(&f1, &f2, c1, c2, wrap, out);
}

pub fn GdipCreateLineBrushFromRect(r: ?*const T.RectF, c1: T.ARGB, c2: T.ARGB, mode: i32, wrap: i32, out: PP) callconv(cc) Status {
    const q = r orelse return T.InvalidParameter;
    if (q.Width == 0 or q.Height == 0) return T.OutOfMemory;
    return lineBrush(paint.rectGrad(q.*, mode), q.*, c1, c2, wrap, out);
}

pub fn GdipCreateLineBrushFromRectI(r: ?*const T.Rect, c1: T.ARGB, c2: T.ARGB, mode: i32, wrap: i32, out: PP) callconv(cc) Status {
    const q = r orelse return T.InvalidParameter;
    const f: T.RectF = .{ .X = @floatFromInt(q.X), .Y = @floatFromInt(q.Y), .Width = @floatFromInt(q.Width), .Height = @floatFromInt(q.Height) };
    return GdipCreateLineBrushFromRect(&f, c1, c2, mode, wrap, out);
}

pub fn GdipCreateLineBrushFromRectWithAngle(r: ?*const T.RectF, c1: T.ARGB, c2: T.ARGB, angle: f32, _: i32, wrap: i32, out: PP) callconv(cc) Status {
    const q = r orelse return T.InvalidParameter;
    if (q.Width == 0 or q.Height == 0) return T.OutOfMemory;
    return lineBrush(paint.angleGrad(q.*, angle), q.*, c1, c2, wrap, out);
}

pub fn GdipCreateLineBrushFromRectWithAngleI(r: ?*const T.Rect, c1: T.ARGB, c2: T.ARGB, angle: f32, scalable: i32, wrap: i32, out: PP) callconv(cc) Status {
    const q = r orelse return T.InvalidParameter;
    const f: T.RectF = .{ .X = @floatFromInt(q.X), .Y = @floatFromInt(q.Y), .Width = @floatFromInt(q.Width), .Height = @floatFromInt(q.Height) };
    return GdipCreateLineBrushFromRectWithAngle(&f, c1, c2, angle, scalable, wrap, out);
}

pub fn GdipSetLineColors(b: P, c1: T.ARGB, c2: T.ARGB) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    x.colors = .{ c1, c2 };
    x.lut_ok = false;
    return T.Ok;
}

pub fn GdipGetLineColors(b: P, out: ?[*]T.ARGB) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    @memcpy((out orelse return T.InvalidParameter)[0..2], &x.colors);
    return T.Ok;
}

pub fn GdipGetLineRect(b: P, out: ?*T.RectF) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Brush, b) orelse return T.InvalidParameter).rect;
    return T.Ok;
}

pub fn GdipGetLineRectI(b: P, out: ?*T.Rect) callconv(cc) Status {
    const r = (of(Brush, b) orelse return T.InvalidParameter).rect;
    (out orelse return T.InvalidParameter).* = .{ .X = @intFromFloat(r.X), .Y = @intFromFloat(r.Y), .Width = @intFromFloat(r.Width), .Height = @intFromFloat(r.Height) };
    return T.Ok;
}

pub fn GdipSetLineGammaCorrection(b: P, on: i32) callconv(cc) Status {
    (of(Brush, b) orelse return T.InvalidParameter).gamma = on != 0;
    return T.Ok;
}

pub fn GdipGetLineGammaCorrection(b: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intFromBool((of(Brush, b) orelse return T.InvalidParameter).gamma);
    return T.Ok;
}

pub fn GdipSetLineWrapMode(b: P, wrap: i32) callconv(cc) Status {
    return GdipSetTextureWrapMode(b, wrap);
}

pub fn GdipGetLineWrapMode(b: P, out: ?*i32) callconv(cc) Status {
    return GdipGetTextureWrapMode(b, out);
}

fn setBlend(x: *Brush, f: ?[*]const f32, p: ?[*]const f32, n: i32) Status {
    if (n < 2) return T.InvalidParameter;
    const fs = a.dupe(f32, (f orelse return T.InvalidParameter)[0..@intCast(n)]) catch return T.OutOfMemory;
    const ps = a.dupe(f32, (p orelse return T.InvalidParameter)[0..@intCast(n)]) catch return T.OutOfMemory;
    a.free(x.blend_f);
    a.free(x.blend_p);
    a.free(x.preset_c);
    a.free(x.preset_p);
    x.preset_c = &.{};
    x.preset_p = &.{};
    x.blend_f = fs;
    x.blend_p = ps;
    x.lut_ok = false;
    return T.Ok;
}

fn setPreset(x: *Brush, c: ?[*]const T.ARGB, p: ?[*]const f32, n: i32) Status {
    if (n < 2) return T.InvalidParameter;
    const cs = a.dupe(u32, (c orelse return T.InvalidParameter)[0..@intCast(n)]) catch return T.OutOfMemory;
    const ps = a.dupe(f32, (p orelse return T.InvalidParameter)[0..@intCast(n)]) catch return T.OutOfMemory;
    a.free(x.preset_c);
    a.free(x.preset_p);
    x.preset_c = cs;
    x.preset_p = ps;
    x.lut_ok = false;
    return T.Ok;
}

pub fn GdipSetLineBlend(b: P, f: ?[*]const f32, p: ?[*]const f32, n: i32) callconv(cc) Status {
    return setBlend(of(Brush, b) orelse return T.InvalidParameter, f, p, n);
}

pub fn GdipGetLineBlendCount(b: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intCast((of(Brush, b) orelse return T.InvalidParameter).blend_f.len);
    return T.Ok;
}

pub fn GdipGetLineBlend(b: P, f: ?[*]f32, p: ?[*]f32, n: i32) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    if (n < x.blend_f.len) return T.InsufficientBuffer;
    @memcpy((f orelse return T.InvalidParameter)[0..x.blend_f.len], x.blend_f);
    @memcpy((p orelse return T.InvalidParameter)[0..x.blend_p.len], x.blend_p);
    return T.Ok;
}

pub fn GdipSetLinePresetBlend(b: P, c: ?[*]const T.ARGB, p: ?[*]const f32, n: i32) callconv(cc) Status {
    return setPreset(of(Brush, b) orelse return T.InvalidParameter, c, p, n);
}

pub fn GdipGetLinePresetBlendCount(b: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intCast((of(Brush, b) orelse return T.InvalidParameter).preset_c.len);
    return T.Ok;
}

pub fn GdipGetLinePresetBlend(b: P, c: ?[*]T.ARGB, p: ?[*]f32, n: i32) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    if (n < x.preset_c.len) return T.InsufficientBuffer;
    @memcpy((c orelse return T.InvalidParameter)[0..x.preset_c.len], x.preset_c);
    @memcpy((p orelse return T.InvalidParameter)[0..x.preset_p.len], x.preset_p);
    return T.Ok;
}

// A bell-shaped blend (focus: its peak, scale: its height)
pub fn GdipSetLineSigmaBlend(b: P, focus: f32, scale: f32) callconv(cc) Status {
    var f: [9]f32 = undefined;
    var p: [9]f32 = undefined;
    for (0..9) |i| {
        const t = @as(f32, @floatFromInt(i)) / 8;
        p[i] = t;
        const d = (t - focus) / 0.25;
        f[i] = scale * @exp(-d * d / 2);
    }
    return GdipSetLineBlend(b, &f, &p, 9);
}

// A triangle blend: 0 at the ends, scale at focus
pub fn GdipSetLineLinearBlend(b: P, focus: f32, scale: f32) callconv(cc) Status {
    const f = [3]f32{ 0, scale, 0 };
    const p = [3]f32{ 0, std.math.clamp(focus, 0, 1), 1 };
    if (focus <= 0) return GdipSetLineBlend(b, &[2]f32{ scale, 0 }, &[2]f32{ 0, 1 }, 2);
    if (focus >= 1) return GdipSetLineBlend(b, &[2]f32{ 0, scale }, &[2]f32{ 0, 1 }, 2);
    return GdipSetLineBlend(b, &f, &p, 3);
}

pub fn GdipSetLineTransform(b: P, m: P) callconv(cc) Status {
    return GdipSetTextureTransform(b, m);
}

pub fn GdipGetLineTransform(b: P, m: P) callconv(cc) Status {
    return GdipGetTextureTransform(b, m);
}

pub fn GdipResetLineTransform(b: P) callconv(cc) Status {
    return GdipResetTextureTransform(b);
}

pub fn GdipMultiplyLineTransform(b: P, m: P, order: i32) callconv(cc) Status {
    return GdipMultiplyTextureTransform(b, m, order);
}

pub fn GdipTranslateLineTransform(b: P, dx: f32, dy: f32, order: i32) callconv(cc) Status {
    return GdipTranslateTextureTransform(b, dx, dy, order);
}

pub fn GdipScaleLineTransform(b: P, sx: f32, sy: f32, order: i32) callconv(cc) Status {
    return GdipScaleTextureTransform(b, sx, sy, order);
}

pub fn GdipRotateLineTransform(b: P, deg: f32, order: i32) callconv(cc) Status {
    return GdipRotateTextureTransform(b, deg, order);
}

// PATH GRADIENTS

fn pathBrush(pts: []const PointF, wrap: i32, src: ?*Path, out: PP) Status {
    if (pts.len < 2) return T.OutOfMemory;
    const boundary = a.dupe(PointF, pts) catch return T.OutOfMemory;
    var c: PointF = .{ .X = 0, .Y = 0 };
    for (pts) |p| {
        c.X += p.X;
        c.Y += p.Y;
    }
    c.X /= @floatFromInt(pts.len);
    c.Y /= @floatFromInt(pts.len);
    var lo: PointF = pts[0];
    var hi: PointF = pts[0];
    for (pts) |p| {
        lo = .{ .X = @min(lo.X, p.X), .Y = @min(lo.Y, p.Y) };
        hi = .{ .X = @max(hi.X, p.X), .Y = @max(hi.Y, p.Y) };
    }
    const surround = a.alloc(u32, 1) catch return T.OutOfMemory;
    surround[0] = 0xFFFFFFFF;
    return newBrush(.{
        .kind = paint.path_gradient,
        .boundary = boundary,
        .center = c,
        .center_color = 0xFF000000,
        .surround = surround,
        .wrap = wrap,
        .rect = .{ .X = lo.X, .Y = lo.Y, .Width = hi.X - lo.X, .Height = hi.Y - lo.Y },
        .source_path = src,
    }, out);
}

pub fn GdipCreatePathGradient(pts: ?[*]const PointF, n: i32, wrap: i32, out: PP) callconv(cc) Status {
    return pathBrush(points(pts, n) orelse return T.InvalidParameter, wrap, null, out);
}

pub fn GdipCreatePathGradientI(pts: ?[*]const T.Point, n: i32, wrap: i32, out: PP) callconv(cc) Status {
    const f = pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return pathBrush(f, wrap, null, out);
}

// The path's first figure, flattened, as the boundary
pub fn GdipCreatePathGradientFromPath(p: T.CP, out: PP) callconv(cc) Status {
    const q = ofConst(Path, p) orelse return T.InvalidParameter;
    var f = geom.flatten(q, .{}, 0.25) catch return T.OutOfMemory;
    defer f.deinit();
    if (f.polys.items.len == 0) return T.OutOfMemory;
    const keep = a.create(Path) catch return T.OutOfMemory;
    keep.* = q.clone() catch return T.OutOfMemory;
    return pathBrush(f.polys.items[0].pts.items, paint.wrap_clamp, keep, out);
}

// The path as given, or the boundary as one closed figure
pub fn GdipGetPathGradientPath(b: P, p: P) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    const q = of(Path, p) orelse return T.InvalidParameter;
    if (x.kind != paint.path_gradient) return T.InvalidParameter;
    q.reset();
    if (x.source_path) |src| return added(q.addPath(src, false));
    return added(q.addPolygon(x.boundary));
}

pub fn GdipSetPathGradientPath(b: P, p: T.CP) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    const q = ofConst(Path, p) orelse return T.InvalidParameter;
    if (x.kind != paint.path_gradient) return T.InvalidParameter;
    var f = geom.flatten(q, .{}, 0.25) catch return T.OutOfMemory;
    defer f.deinit();
    if (f.polys.items.len == 0 or f.polys.items[0].pts.items.len < 2) return T.InvalidParameter;
    var tmp: ?*anyopaque = null;
    const keep = stroke.copyPath(q) catch return T.OutOfMemory;
    const s = pathBrush(f.polys.items[0].pts.items, x.wrap, keep, &tmp);
    if (s != T.Ok) return s;
    const nb = of(Brush, tmp).?;
    // the new boundary and its centre, the rest kept:
    std.mem.swap([]PointF, &x.boundary, &nb.boundary);
    std.mem.swap(?*Path, &x.source_path, &nb.source_path);
    x.center = nb.center;
    x.rect = nb.rect;
    if (x.surround.len > x.boundary.len) std.mem.swap([]u32, &x.surround, &nb.surround);
    x.lut_ok = false;
    _ = GdipDeleteBrush(tmp);
    return T.Ok;
}

pub fn GdipGetPathGradientCenterColor(b: P, out: ?*T.ARGB) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Brush, b) orelse return T.InvalidParameter).center_color;
    return T.Ok;
}

pub fn GdipSetPathGradientCenterColor(b: P, c: T.ARGB) callconv(cc) Status {
    (of(Brush, b) orelse return T.InvalidParameter).center_color = c;
    return T.Ok;
}

pub fn GdipGetPathGradientCenterPoint(b: P, out: ?*PointF) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Brush, b) orelse return T.InvalidParameter).center;
    return T.Ok;
}

pub fn GdipGetPathGradientCenterPointI(b: P, out: ?*T.Point) callconv(cc) Status {
    const c = (of(Brush, b) orelse return T.InvalidParameter).center;
    (out orelse return T.InvalidParameter).* = .{ .X = @intFromFloat(@round(c.X)), .Y = @intFromFloat(@round(c.Y)) };
    return T.Ok;
}

pub fn GdipSetPathGradientCenterPoint(b: P, p: ?*const PointF) callconv(cc) Status {
    (of(Brush, b) orelse return T.InvalidParameter).center = (p orelse return T.InvalidParameter).*;
    return T.Ok;
}

pub fn GdipSetPathGradientCenterPointI(b: P, p: ?*const T.Point) callconv(cc) Status {
    const q = p orelse return T.InvalidParameter;
    (of(Brush, b) orelse return T.InvalidParameter).center = .{ .X = @floatFromInt(q.X), .Y = @floatFromInt(q.Y) };
    return T.Ok;
}

pub fn GdipGetPathGradientPointCount(b: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intCast((of(Brush, b) orelse return T.InvalidParameter).boundary.len);
    return T.Ok;
}

pub fn GdipGetPathGradientSurroundColorCount(b: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intCast((of(Brush, b) orelse return T.InvalidParameter).surround.len);
    return T.Ok;
}

pub fn GdipGetPathGradientSurroundColorsWithCount(b: P, out: ?[*]T.ARGB, n: ?*i32) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    const k = n orelse return T.InvalidParameter;
    if (k.* < x.surround.len) return T.InsufficientBuffer;
    @memcpy((out orelse return T.InvalidParameter)[0..x.surround.len], x.surround);
    k.* = @intCast(x.surround.len);
    return T.Ok;
}

pub fn GdipSetPathGradientSurroundColorsWithCount(b: P, c: ?[*]const T.ARGB, n: ?*i32) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    const k = n orelse return T.InvalidParameter;
    if (k.* <= 0 or k.* > x.boundary.len) return T.InvalidParameter;
    const cs = a.dupe(u32, (c orelse return T.InvalidParameter)[0..@intCast(k.*)]) catch return T.OutOfMemory;
    a.free(x.surround);
    x.surround = cs;
    return T.Ok;
}

pub fn GdipGetPathGradientRect(b: P, out: ?*T.RectF) callconv(cc) Status {
    return GdipGetLineRect(b, out);
}

pub fn GdipGetPathGradientRectI(b: P, out: ?*T.Rect) callconv(cc) Status {
    return GdipGetLineRectI(b, out);
}

pub fn GdipSetPathGradientBlend(b: P, f: ?[*]const f32, p: ?[*]const f32, n: i32) callconv(cc) Status {
    return GdipSetLineBlend(b, f, p, n);
}

pub fn GdipGetPathGradientBlendCount(b: P, out: ?*i32) callconv(cc) Status {
    return GdipGetLineBlendCount(b, out);
}

pub fn GdipGetPathGradientBlend(b: P, f: ?[*]f32, p: ?[*]f32, n: i32) callconv(cc) Status {
    return GdipGetLineBlend(b, f, p, n);
}

pub fn GdipSetPathGradientPresetBlend(b: P, c: ?[*]const T.ARGB, p: ?[*]const f32, n: i32) callconv(cc) Status {
    return GdipSetLinePresetBlend(b, c, p, n);
}

pub fn GdipGetPathGradientPresetBlendCount(b: P, out: ?*i32) callconv(cc) Status {
    return GdipGetLinePresetBlendCount(b, out);
}

pub fn GdipGetPathGradientPresetBlend(b: P, c: ?[*]T.ARGB, p: ?[*]f32, n: i32) callconv(cc) Status {
    return GdipGetLinePresetBlend(b, c, p, n);
}

pub fn GdipSetPathGradientSigmaBlend(b: P, focus: f32, scale: f32) callconv(cc) Status {
    return GdipSetLineSigmaBlend(b, focus, scale);
}

pub fn GdipSetPathGradientLinearBlend(b: P, focus: f32, scale: f32) callconv(cc) Status {
    return GdipSetLineLinearBlend(b, focus, scale);
}

pub fn GdipSetPathGradientFocusScales(b: P, sx: f32, sy: f32) callconv(cc) Status {
    (of(Brush, b) orelse return T.InvalidParameter).focus = .{ .X = sx, .Y = sy };
    return T.Ok;
}

pub fn GdipGetPathGradientFocusScales(b: P, sx: ?*f32, sy: ?*f32) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    (sx orelse return T.InvalidParameter).* = x.focus.X;
    (sy orelse return T.InvalidParameter).* = x.focus.Y;
    return T.Ok;
}

pub fn GdipSetPathGradientWrapMode(b: P, wrap: i32) callconv(cc) Status {
    return GdipSetTextureWrapMode(b, wrap);
}

pub fn GdipGetPathGradientWrapMode(b: P, out: ?*i32) callconv(cc) Status {
    return GdipGetTextureWrapMode(b, out);
}

pub fn GdipSetPathGradientGammaCorrection(b: P, on: i32) callconv(cc) Status {
    return GdipSetLineGammaCorrection(b, on);
}

pub fn GdipGetPathGradientGammaCorrection(b: P, out: ?*i32) callconv(cc) Status {
    return GdipGetLineGammaCorrection(b, out);
}

pub fn GdipSetPathGradientTransform(b: P, m: P) callconv(cc) Status {
    return GdipSetTextureTransform(b, m);
}

pub fn GdipGetPathGradientTransform(b: P, m: P) callconv(cc) Status {
    return GdipGetTextureTransform(b, m);
}

pub fn GdipResetPathGradientTransform(b: P) callconv(cc) Status {
    return GdipResetTextureTransform(b);
}

pub fn GdipMultiplyPathGradientTransform(b: P, m: P, order: i32) callconv(cc) Status {
    return GdipMultiplyTextureTransform(b, m, order);
}

pub fn GdipTranslatePathGradientTransform(b: P, dx: f32, dy: f32, order: i32) callconv(cc) Status {
    return GdipTranslateTextureTransform(b, dx, dy, order);
}

pub fn GdipScalePathGradientTransform(b: P, sx: f32, sy: f32, order: i32) callconv(cc) Status {
    return GdipScaleTextureTransform(b, sx, sy, order);
}

pub fn GdipRotatePathGradientTransform(b: P, deg: f32, order: i32) callconv(cc) Status {
    return GdipRotateTextureTransform(b, deg, order);
}

// PENS

const Pen = stroke.Pen;

// Width in unit (UnitWorld 0, Pixel 2 ...: drawn in the world's)
pub fn GdipCreatePen1(c: T.ARGB, width: f32, unit: i32, out: PP) callconv(cc) Status {
    return give(out, new(Pen, .{ .width = width, .unit = unit, .brush = .{ .kind = paint.solid, .color = c } }) catch return T.OutOfMemory);
}

pub fn GdipCreatePen2(b: P, width: f32, unit: i32, out: PP) callconv(cc) Status {
    const x = of(Brush, b) orelse return T.InvalidParameter;
    return give(out, new(Pen, .{ .width = width, .unit = unit, .brush = x.clone() catch return T.OutOfMemory }) catch return T.OutOfMemory);
}

pub fn GdipClonePen(p: P, out: PP) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    return give(out, new(Pen, x.clone() catch return T.OutOfMemory) catch return T.OutOfMemory);
}

pub fn GdipDeletePen(p: P) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    x.deinit();
    a.destroy(x);
    return T.Ok;
}

pub fn GdipSetPenWidth(p: P, w: f32) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).width = w;
    return T.Ok;
}

pub fn GdipGetPenWidth(p: P, out: ?*f32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Pen, p) orelse return T.InvalidParameter).width;
    return T.Ok;
}

pub fn GdipSetPenUnit(p: P, unit: i32) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).unit = unit;
    return T.Ok;
}

pub fn GdipGetPenUnit(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Pen, p) orelse return T.InvalidParameter).unit;
    return T.Ok;
}

pub fn GdipSetPenColor(p: P, c: T.ARGB) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    x.brush.deinit();
    x.brush = .{ .kind = paint.solid, .color = c };
    return T.Ok;
}

pub fn GdipGetPenColor(p: P, out: ?*T.ARGB) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    if (x.brush.kind != paint.solid) return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = x.brush.color;
    return T.Ok;
}

pub fn GdipSetPenBrushFill(p: P, b: P) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    const nb = (of(Brush, b) orelse return T.InvalidParameter).clone() catch return T.OutOfMemory;
    x.brush.deinit();
    x.brush = nb;
    return T.Ok;
}

pub fn GdipGetPenBrushFill(p: P, out: PP) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    return newBrush(x.brush.clone() catch return T.OutOfMemory, out);
}

pub fn GdipGetPenFillType(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Pen, p) orelse return T.InvalidParameter).brush.kind;
    return T.Ok;
}

// A plain cap drops the custom one
fn setCap(slot: *?*Cap, field: *i32, cap: i32) void {
    if (slot.*) |c| c.destroy();
    slot.* = null;
    field.* = cap;
}

pub fn GdipSetPenLineCap197819(p: P, start: i32, end: i32, dash: i32) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    setCap(&x.custom_start, &x.start_cap, start);
    setCap(&x.custom_end, &x.end_cap, end);
    x.dash_cap = dash;
    return T.Ok;
}

pub fn GdipSetPenStartCap(p: P, cap: i32) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    setCap(&x.custom_start, &x.start_cap, cap);
    return T.Ok;
}

pub fn GdipSetPenEndCap(p: P, cap: i32) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    setCap(&x.custom_end, &x.end_cap, cap);
    return T.Ok;
}

pub fn GdipSetPenDashCap197819(p: P, cap: i32) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).dash_cap = cap;
    return T.Ok;
}

pub fn GdipGetPenStartCap(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Pen, p) orelse return T.InvalidParameter).start_cap;
    return T.Ok;
}

pub fn GdipGetPenEndCap(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Pen, p) orelse return T.InvalidParameter).end_cap;
    return T.Ok;
}

pub fn GdipGetPenDashCap197819(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Pen, p) orelse return T.InvalidParameter).dash_cap;
    return T.Ok;
}

pub fn GdipSetPenLineJoin(p: P, join: i32) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).join = join;
    return T.Ok;
}

pub fn GdipGetPenLineJoin(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Pen, p) orelse return T.InvalidParameter).join;
    return T.Ok;
}

pub fn GdipSetPenMiterLimit(p: P, m: f32) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).miter = @max(m, 1);
    return T.Ok;
}

pub fn GdipGetPenMiterLimit(p: P, out: ?*f32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Pen, p) orelse return T.InvalidParameter).miter;
    return T.Ok;
}

pub fn GdipSetPenMode(p: P, mode: i32) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).alignment = mode;
    return T.Ok;
}

pub fn GdipGetPenMode(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Pen, p) orelse return T.InvalidParameter).alignment;
    return T.Ok;
}

pub fn GdipSetPenDashStyle(p: P, style: i32) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).dash_style = style;
    return T.Ok;
}

pub fn GdipGetPenDashStyle(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Pen, p) orelse return T.InvalidParameter).dash_style;
    return T.Ok;
}

pub fn GdipSetPenDashOffset(p: P, off: f32) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).dash_offset = off;
    return T.Ok;
}

pub fn GdipGetPenDashOffset(p: P, out: ?*f32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(Pen, p) orelse return T.InvalidParameter).dash_offset;
    return T.Ok;
}

pub fn GdipSetPenDashArray(p: P, d: ?[*]const f32, n: i32) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    if (n <= 0) return T.InvalidParameter;
    const ds = a.dupe(f32, (d orelse return T.InvalidParameter)[0..@intCast(n)]) catch return T.OutOfMemory;
    for (ds) |v| if (v <= 0) {
        a.free(ds);
        return T.InvalidParameter;
    };
    a.free(x.dashes);
    x.dashes = ds;
    x.dash_style = 5;
    return T.Ok;
}

pub fn GdipGetPenDashCount(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intCast((of(Pen, p) orelse return T.InvalidParameter).pattern().len);
    return T.Ok;
}

pub fn GdipGetPenDashArray(p: P, out: ?[*]f32, n: i32) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    const pat = x.pattern();
    if (n < pat.len) return T.InsufficientBuffer;
    @memcpy((out orelse return T.InvalidParameter)[0..pat.len], pat);
    return T.Ok;
}

pub fn GdipSetPenCompoundArray(p: P, d: ?[*]const f32, n: i32) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    if (n < 2) return T.InvalidParameter;
    const ds = a.dupe(f32, (d orelse return T.InvalidParameter)[0..@intCast(n)]) catch return T.OutOfMemory;
    a.free(x.compound);
    x.compound = ds;
    return T.Ok;
}

pub fn GdipGetPenCompoundCount(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intCast((of(Pen, p) orelse return T.InvalidParameter).compound.len);
    return T.Ok;
}

pub fn GdipSetPenTransform(p: P, m: P) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).xform = (of(Matrix, m) orelse return T.InvalidParameter).*;
    return T.Ok;
}

pub fn GdipGetPenTransform(p: P, m: P) callconv(cc) Status {
    (of(Matrix, m) orelse return T.InvalidParameter).* = (of(Pen, p) orelse return T.InvalidParameter).xform;
    return T.Ok;
}

pub fn GdipResetPenTransform(p: P) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).xform = .{};
    return T.Ok;
}

pub fn GdipScalePenTransform(p: P, sx: f32, sy: f32, order: i32) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).xform.combine(Matrix.scaling(sx, sy), order);
    return T.Ok;
}

pub fn GdipMultiplyPenTransform(p: P, m: T.CP, order: i32) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).xform.combine((ofConst(Matrix, m) orelse return T.InvalidParameter).*, order);
    return T.Ok;
}

pub fn GdipTranslatePenTransform(p: P, dx: f32, dy: f32, order: i32) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).xform.combine(Matrix.translation(dx, dy), order);
    return T.Ok;
}

pub fn GdipRotatePenTransform(p: P, deg: f32, order: i32) callconv(cc) Status {
    (of(Pen, p) orelse return T.InvalidParameter).xform.combine(Matrix.rotation(deg), order);
    return T.Ok;
}

pub fn GdipGetPenCompoundArray(p: P, out: ?[*]f32, n: i32) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    if (n < x.compound.len) return T.InsufficientBuffer;
    @memcpy((out orelse return T.InvalidParameter)[0..x.compound.len], x.compound);
    return T.Ok;
}

// CUSTOM CAPS: the pen keeps its own copy (LineCapCustom)

const Cap = stroke.Cap;

fn setCustom(slot: *?*Cap, cap: *i32, c: P) Status {
    const n = (of(Cap, c) orelse return T.InvalidParameter).copy() catch return T.OutOfMemory;
    if (slot.*) |old| old.destroy();
    slot.* = n;
    cap.* = stroke.cap_custom;
    return T.Ok;
}

fn getCustom(slot: ?*Cap, out: PP) Status {
    const o = out orelse return T.InvalidParameter;
    o.* = if (slot) |c| c.copy() catch return T.OutOfMemory else null;
    return T.Ok;
}

pub fn GdipSetPenCustomStartCap(p: P, c: P) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    return setCustom(&x.custom_start, &x.start_cap, c);
}

pub fn GdipSetPenCustomEndCap(p: P, c: P) callconv(cc) Status {
    const x = of(Pen, p) orelse return T.InvalidParameter;
    return setCustom(&x.custom_end, &x.end_cap, c);
}

pub fn GdipGetPenCustomStartCap(p: P, out: PP) callconv(cc) Status {
    return getCustom((of(Pen, p) orelse return T.InvalidParameter).custom_start, out);
}

pub fn GdipGetPenCustomEndCap(p: P, out: PP) callconv(cc) Status {
    return getCustom((of(Pen, p) orelse return T.InvalidParameter).custom_end, out);
}

// A cap's outline (fill path) or the stroke path; the stroke one
// wins, as in GDI+
pub fn GdipCreateCustomLineCap(fill_path: P, line_path: P, base: i32, inset: f32, out: PP) callconv(cc) Status {
    const fp = of(Path, fill_path);
    const lp = of(Path, line_path);
    if (fp == null and lp == null) return T.InvalidParameter;
    const c = new(Cap, .{ .base_cap = base, .base_inset = inset }) catch return T.OutOfMemory;
    c.fill = stroke.copyPath(fp) catch {
        c.destroy();
        return T.OutOfMemory;
    };
    c.line = stroke.copyPath(lp) catch {
        c.destroy();
        return T.OutOfMemory;
    };
    return give(out, c);
}

// Height and width in pen widths; its inset follows them
pub fn GdipCreateAdjustableArrowCap(h: f32, w: f32, filled: i32, out: PP) callconv(cc) Status {
    const c = new(Cap, .{ .arrow = true, .height = h, .width = w, .filled = filled != 0, .base_cap = stroke.cap_triangle }) catch return T.OutOfMemory;
    arrowInset(c);
    return give(out, c);
}

fn arrowInset(c: *Cap) void {
    c.base_inset = if (c.width != 0) c.height / c.width else 0;
}

pub fn GdipCloneCustomLineCap(c: P, out: PP) callconv(cc) Status {
    const x = of(Cap, c) orelse return T.InvalidParameter;
    return give(out, x.copy() catch return T.OutOfMemory);
}

pub fn GdipDeleteCustomLineCap(c: P) callconv(cc) Status {
    (of(Cap, c) orelse return T.InvalidParameter).destroy();
    return T.Ok;
}

pub fn GdipGetCustomLineCapType(c: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intFromBool((of(Cap, c) orelse return T.InvalidParameter).arrow);
    return T.Ok;
}

pub fn GdipSetCustomLineCapStrokeCaps(c: P, start: i32, end: i32) callconv(cc) Status {
    const x = of(Cap, c) orelse return T.InvalidParameter;
    x.start_cap = start;
    x.end_cap = end;
    return T.Ok;
}

pub fn GdipGetCustomLineCapStrokeCaps(c: P, start: ?*i32, end: ?*i32) callconv(cc) Status {
    const x = of(Cap, c) orelse return T.InvalidParameter;
    (start orelse return T.InvalidParameter).* = x.start_cap;
    (end orelse return T.InvalidParameter).* = x.end_cap;
    return T.Ok;
}

// The base: flat, square, round or triangle
pub fn GdipSetCustomLineCapBaseCap(c: P, base: i32) callconv(cc) Status {
    const x = of(Cap, c) orelse return T.InvalidParameter;
    if (base < stroke.cap_flat or base > stroke.cap_triangle) return T.InvalidParameter;
    x.base_cap = base;
    return T.Ok;
}

fn capGetter(comptime field: []const u8, comptime V: type) fn (P, ?*V) callconv(cc) Status {
    return struct {
        fn f(c: P, out: ?*V) callconv(cc) Status {
            const x = of(Cap, c) orelse return T.InvalidParameter;
            const v = @field(x, field);
            (out orelse return T.InvalidParameter).* = if (V == i32 and @TypeOf(v) == bool) @intFromBool(v) else v;
            return T.Ok;
        }
    }.f;
}

fn capSetter(comptime field: []const u8, comptime V: type) fn (P, V) callconv(cc) Status {
    return struct {
        fn f(c: P, v: V) callconv(cc) Status {
            const x = of(Cap, c) orelse return T.InvalidParameter;
            @field(x, field) = if (@TypeOf(@field(x, field)) == bool) v != 0 else v;
            if (x.arrow and comptime (std.mem.eql(u8, field, "height") or std.mem.eql(u8, field, "width"))) arrowInset(x);
            return T.Ok;
        }
    }.f;
}

pub const GdipGetCustomLineCapBaseCap = capGetter("base_cap", i32);
pub const GdipGetCustomLineCapBaseInset = capGetter("base_inset", f32);
pub const GdipSetCustomLineCapBaseInset = capSetter("base_inset", f32);
pub const GdipGetCustomLineCapStrokeJoin = capGetter("join", i32);
pub const GdipSetCustomLineCapStrokeJoin = capSetter("join", i32);
pub const GdipGetCustomLineCapWidthScale = capGetter("width_scale", f32);
pub const GdipSetCustomLineCapWidthScale = capSetter("width_scale", f32);
pub const GdipGetAdjustableArrowCapHeight = capGetter("height", f32);
pub const GdipSetAdjustableArrowCapHeight = capSetter("height", f32);
pub const GdipGetAdjustableArrowCapWidth = capGetter("width", f32);
pub const GdipSetAdjustableArrowCapWidth = capSetter("width", f32);
pub const GdipGetAdjustableArrowCapMiddleInset = capGetter("middle_inset", f32);
pub const GdipSetAdjustableArrowCapMiddleInset = capSetter("middle_inset", f32);
pub const GdipGetAdjustableArrowCapFillState = capGetter("filled", i32);
pub const GdipSetAdjustableArrowCapFillState = capSetter("filled", i32);

// REGIONS

const Region = region.Region;

fn newRegion(s: region.Shape, out: PP) Status {
    const r = a.create(Region) catch return T.OutOfMemory;
    r.* = Region.init(s) catch return T.OutOfMemory;
    return give(out, r);
}

fn rectF(r: T.Rect) T.RectF {
    return .{ .X = @floatFromInt(r.X), .Y = @floatFromInt(r.Y), .Width = @floatFromInt(r.Width), .Height = @floatFromInt(r.Height) };
}

pub fn GdipCreateRegion(out: PP) callconv(cc) Status {
    return newRegion(.infinite, out);
}

pub fn GdipCreateRegionRect(r: ?*const T.RectF, out: PP) callconv(cc) Status {
    return newRegion(.{ .rect = (r orelse return T.InvalidParameter).* }, out);
}

pub fn GdipCreateRegionRectI(r: ?*const T.Rect, out: PP) callconv(cc) Status {
    return newRegion(.{ .rect = rectF((r orelse return T.InvalidParameter).*) }, out);
}

pub fn GdipCreateRegionPath(p: P, out: PP) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    return newRegion(.{ .path = q.clone() catch return T.OutOfMemory }, out);
}

// From an HRGN: its rectangles (GDI's GetRegionData)
pub fn GdipCreateRegionHrgn(h: usize, out: PP) callconv(cc) Status {
    const g = G() orelse return T.GenericError;
    const n = g.GetRegionData(h, 0, null);
    if (n == 0) return T.InvalidParameter;
    const buf = a.alignedAlloc(u8, 8, n) catch return T.OutOfMemory;
    defer a.free(buf);
    if (g.GetRegionData(h, n, @ptrCast(buf.ptr)) == 0) return T.InvalidParameter;
    return GdipCreateRegionRgnData(buf.ptr, @intCast(n), out);
}

// RGNDATA: a 32-byte header (its rectangle count at 8), then RECTs
pub fn GdipCreateRegionRgnData(data: ?[*]const u8, size: i32, out: PP) callconv(cc) Status {
    const d = data orelse return T.InvalidParameter;
    if (size < 32) return T.InvalidParameter;
    const count = std.mem.readInt(u32, d[8..12], .little);
    if (32 + count * 16 > size) return T.InvalidParameter;
    var p: Path = .{ .winding = true };
    for (0..count) |i| {
        const at = 32 + i * 16;
        const l: f32 = @floatFromInt(std.mem.readInt(i32, d[at..][0..4], .little));
        const t: f32 = @floatFromInt(std.mem.readInt(i32, d[at + 4 ..][0..4], .little));
        const r: f32 = @floatFromInt(std.mem.readInt(i32, d[at + 8 ..][0..4], .little));
        const b: f32 = @floatFromInt(std.mem.readInt(i32, d[at + 12 ..][0..4], .little));
        p.addRect(l, t, r - l, b - t) catch return T.OutOfMemory;
    }
    return newRegion(if (count == 0) .empty else .{ .path = p }, out);
}

pub fn GdipCloneRegion(r: P, out: PP) callconv(cc) Status {
    const x = of(Region, r) orelse return T.InvalidParameter;
    const c = a.create(Region) catch return T.OutOfMemory;
    c.* = x.clone() catch return T.OutOfMemory;
    return give(out, c);
}

pub fn GdipDeleteRegion(r: P) callconv(cc) Status {
    const x = of(Region, r) orelse return T.InvalidParameter;
    x.deinit();
    a.destroy(x);
    return T.Ok;
}

pub fn GdipSetInfinite(r: P) callconv(cc) Status {
    (of(Region, r) orelse return T.InvalidParameter).set(.infinite) catch return T.OutOfMemory;
    return T.Ok;
}

pub fn GdipSetEmpty(r: P) callconv(cc) Status {
    (of(Region, r) orelse return T.InvalidParameter).set(.empty) catch return T.OutOfMemory;
    return T.Ok;
}

pub fn GdipCombineRegionRect(r: P, q: ?*const T.RectF, mode: i32) callconv(cc) Status {
    (of(Region, r) orelse return T.InvalidParameter).combine(mode, .{ .rect = (q orelse return T.InvalidParameter).* }) catch return T.OutOfMemory;
    return T.Ok;
}

pub fn GdipCombineRegionRectI(r: P, q: ?*const T.Rect, mode: i32) callconv(cc) Status {
    const f = rectF((q orelse return T.InvalidParameter).*);
    return GdipCombineRegionRect(r, &f, mode);
}

pub fn GdipCombineRegionPath(r: P, p: P, mode: i32) callconv(cc) Status {
    const q = of(Path, p) orelse return T.InvalidParameter;
    (of(Region, r) orelse return T.InvalidParameter).combine(mode, .{ .path = q.clone() catch return T.OutOfMemory }) catch return T.OutOfMemory;
    return T.Ok;
}

pub fn GdipCombineRegionRegion(r: P, o: P, mode: i32) callconv(cc) Status {
    (of(Region, r) orelse return T.InvalidParameter).combineRegion(mode, of(Region, o) orelse return T.InvalidParameter) catch return T.OutOfMemory;
    return T.Ok;
}

pub fn GdipTranslateRegion(r: P, dx: f32, dy: f32) callconv(cc) Status {
    (of(Region, r) orelse return T.InvalidParameter).transform(Matrix.translation(dx, dy)) catch return T.OutOfMemory;
    return T.Ok;
}

pub fn GdipTranslateRegionI(r: P, dx: i32, dy: i32) callconv(cc) Status {
    return GdipTranslateRegion(r, @floatFromInt(dx), @floatFromInt(dy));
}

pub fn GdipTransformRegion(r: P, m: P) callconv(cc) Status {
    (of(Region, r) orelse return T.InvalidParameter).transform((of(Matrix, m) orelse return T.InvalidParameter).*) catch return T.OutOfMemory;
    return T.Ok;
}

// Through the graphics' transform (none: the identity)
pub fn regionPixels(r: *const Region, g: P) !zdos.gdi.Region {
    const m: Matrix = if (graphics.of(g)) |x| x.toDevice(false) else .{};
    return r.pixels(m, region.everything);
}

pub fn GdipGetRegionBounds(r: P, g: P, out: ?*T.RectF) callconv(cc) Status {
    const x = of(Region, r) orelse return T.InvalidParameter;
    const o = out orelse return T.InvalidParameter;
    if (x.isInfinite()) {
        o.* = .{ .X = -4194304, .Y = -4194304, .Width = 8388608, .Height = 8388608 };
        return T.Ok;
    }
    var px = regionPixels(x, g) catch return T.OutOfMemory;
    defer px.deinit();
    const b = px.bounds();
    o.* = .{ .X = @floatFromInt(b.left), .Y = @floatFromInt(b.top), .Width = @floatFromInt(b.right - b.left), .Height = @floatFromInt(b.bottom - b.top) };
    return T.Ok;
}

pub fn GdipGetRegionBoundsI(r: P, g: P, out: ?*T.Rect) callconv(cc) Status {
    var f: T.RectF = undefined;
    const s = GdipGetRegionBounds(r, g, &f);
    if (s != T.Ok) return s;
    (out orelse return T.InvalidParameter).* = .{ .X = @intFromFloat(f.X), .Y = @intFromFloat(f.Y), .Width = @intFromFloat(f.Width), .Height = @intFromFloat(f.Height) };
    return T.Ok;
}

pub fn GdipIsEmptyRegion(r: P, g: P, out: ?*i32) callconv(cc) Status {
    const x = of(Region, r) orelse return T.InvalidParameter;
    var px = regionPixels(x, g) catch return T.OutOfMemory;
    defer px.deinit();
    (out orelse return T.InvalidParameter).* = @intFromBool(px.isEmpty());
    return T.Ok;
}

pub fn GdipIsInfiniteRegion(r: P, _: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intFromBool((of(Region, r) orelse return T.InvalidParameter).isInfinite());
    return T.Ok;
}

pub fn GdipIsEqualRegion(r: P, o: P, g: P, out: ?*i32) callconv(cc) Status {
    const x = of(Region, r) orelse return T.InvalidParameter;
    const y = of(Region, o) orelse return T.InvalidParameter;
    var p1 = regionPixels(x, g) catch return T.OutOfMemory;
    defer p1.deinit();
    var p2 = regionPixels(y, g) catch return T.OutOfMemory;
    defer p2.deinit();
    // equal: each holds the other (the areas match, one inside):
    var same = p1.area() == p2.area();
    if (same) for (p1.items()) |q| {
        var t = zdos.gdi.Region.init(a);
        defer t.deinit();
        t.copyFrom(&p2) catch return T.OutOfMemory;
        t.intersect(q);
        if (t.area() != q.area()) {
            same = false;
            break;
        }
    };
    (out orelse return T.InvalidParameter).* = @intFromBool(same);
    return T.Ok;
}

pub fn GdipIsVisibleRegionPoint(r: P, x: f32, y: f32, g: P, out: ?*i32) callconv(cc) Status {
    const q = of(Region, r) orelse return T.InvalidParameter;
    var px = regionPixels(q, g) catch return T.OutOfMemory;
    defer px.deinit();
    (out orelse return T.InvalidParameter).* = @intFromBool(px.contains(@intFromFloat(@floor(x)), @intFromFloat(@floor(y))));
    return T.Ok;
}

pub fn GdipIsVisibleRegionPointI(r: P, x: i32, y: i32, g: P, out: ?*i32) callconv(cc) Status {
    return GdipIsVisibleRegionPoint(r, @floatFromInt(x), @floatFromInt(y), g, out);
}

pub fn GdipIsVisibleRegionRect(r: P, x: f32, y: f32, w: f32, h: f32, g: P, out: ?*i32) callconv(cc) Status {
    const q = of(Region, r) orelse return T.InvalidParameter;
    var px = regionPixels(q, g) catch return T.OutOfMemory;
    defer px.deinit();
    const rr: zdos.gdi.Rect = .{ .left = @intFromFloat(@floor(x)), .top = @intFromFloat(@floor(y)), .right = @intFromFloat(@ceil(x + w)), .bottom = @intFromFloat(@ceil(y + h)) };
    var any = false;
    for (px.items()) |p| if (p.overlaps(rr)) {
        any = true;
        break;
    };
    (out orelse return T.InvalidParameter).* = @intFromBool(any);
    return T.Ok;
}

pub fn GdipIsVisibleRegionRectI(r: P, x: i32, y: i32, w: i32, h: i32, g: P, out: ?*i32) callconv(cc) Status {
    return GdipIsVisibleRegionRect(r, @floatFromInt(x), @floatFromInt(y), @floatFromInt(w), @floatFromInt(h), g, out);
}

// As an HRGN of GDI's (infinite: NULL, as GDI+ gives)
pub fn GdipGetRegionHRgn(r: P, g: P, out: ?*usize) callconv(cc) Status {
    const x = of(Region, r) orelse return T.InvalidParameter;
    const o = out orelse return T.InvalidParameter;
    if (x.isInfinite()) {
        o.* = 0;
        return T.Ok;
    }
    const gd = G() orelse return T.GenericError;
    var px = regionPixels(x, g) catch return T.OutOfMemory;
    defer px.deinit();
    var h = gd.CreateRectRgn(0, 0, 0, 0);
    for (px.items()) |q| {
        const part = gd.CreateRectRgn(q.left, q.top, q.right, q.bottom);
        _ = gd.CombineRgn(h, h, part, 2); // RGN_OR
        _ = gd.DeleteObject(part);
    }
    if (h == 0) h = 0;
    o.* = h;
    return T.Ok;
}

// The region's pixels as RGNDATA (the identity's)
pub fn GdipGetRegionDataSize(r: P, out: ?*u32) callconv(cc) Status {
    const x = of(Region, r) orelse return T.InvalidParameter;
    var px = x.pixels(.{}, region.everything) catch return T.OutOfMemory;
    defer px.deinit();
    (out orelse return T.InvalidParameter).* = @intCast(32 + px.items().len * 16);
    return T.Ok;
}

pub fn GdipGetRegionData(r: P, buf: ?[*]u8, size: u32, filled: ?*u32) callconv(cc) Status {
    const x = of(Region, r) orelse return T.InvalidParameter;
    var px = x.pixels(.{}, region.everything) catch return T.OutOfMemory;
    defer px.deinit();
    const need: u32 = @intCast(32 + px.items().len * 16);
    if (size < need) return T.InsufficientBuffer;
    const b = buf orelse return T.InvalidParameter;
    const bb = px.bounds();
    std.mem.writeInt(u32, b[0..4], 32, .little);
    std.mem.writeInt(u32, b[4..8], 1, .little); // RDH_RECTANGLES
    std.mem.writeInt(u32, b[8..12], @intCast(px.items().len), .little);
    std.mem.writeInt(u32, b[12..16], @intCast(px.items().len * 16), .little);
    std.mem.writeInt(i32, b[16..20], bb.left, .little);
    std.mem.writeInt(i32, b[20..24], bb.top, .little);
    std.mem.writeInt(i32, b[24..28], bb.right, .little);
    std.mem.writeInt(i32, b[28..32], bb.bottom, .little);
    for (px.items(), 0..) |q, i| {
        const at = 32 + i * 16;
        std.mem.writeInt(i32, b[at..][0..4], q.left, .little);
        std.mem.writeInt(i32, b[at + 4 ..][0..4], q.top, .little);
        std.mem.writeInt(i32, b[at + 8 ..][0..4], q.right, .little);
        std.mem.writeInt(i32, b[at + 12 ..][0..4], q.bottom, .little);
    }
    if (filled) |f| f.* = need;
    return T.Ok;
}

pub fn GdipGetRegionScansCount(r: P, out: ?*u32, m: P) callconv(cc) Status {
    const x = of(Region, r) orelse return T.InvalidParameter;
    const mm: Matrix = if (of(Matrix, m)) |q| q.* else .{};
    var px = x.pixels(mm, region.everything) catch return T.OutOfMemory;
    defer px.deinit();
    (out orelse return T.InvalidParameter).* = @intCast(px.items().len);
    return T.Ok;
}

pub fn GdipGetRegionScans(r: P, rs: ?[*]T.RectF, n: ?*i32, m: P) callconv(cc) Status {
    const x = of(Region, r) orelse return T.InvalidParameter;
    const mm: Matrix = if (of(Matrix, m)) |q| q.* else .{};
    var px = x.pixels(mm, region.everything) catch return T.OutOfMemory;
    defer px.deinit();
    const k = n orelse return T.InvalidParameter;
    if (rs) |o| for (px.items(), 0..) |q, i| {
        o[i] = .{ .X = @floatFromInt(q.left), .Y = @floatFromInt(q.top), .Width = @floatFromInt(q.right - q.left), .Height = @floatFromInt(q.bottom - q.top) };
    };
    k.* = @intCast(px.items().len);
    return T.Ok;
}

pub fn GdipGetRegionScansI(r: P, rs: ?[*]T.Rect, n: ?*i32, m: P) callconv(cc) Status {
    const x = of(Region, r) orelse return T.InvalidParameter;
    const mm: Matrix = if (of(Matrix, m)) |q| q.* else .{};
    var px = x.pixels(mm, region.everything) catch return T.OutOfMemory;
    defer px.deinit();
    const k = n orelse return T.InvalidParameter;
    if (rs) |o| for (px.items(), 0..) |q, i| {
        o[i] = .{ .X = q.left, .Y = q.top, .Width = q.right - q.left, .Height = q.bottom - q.top };
    };
    k.* = @intCast(px.items().len);
    return T.Ok;
}

// IMAGE ATTRIBUTES: a colour matrix, a colour key, the wrap mode, an
// output channel

pub const Attributes = struct {
    matrix: ?T.ColorMatrix = null,
    gray: bool = false,
    key_lo: u32 = 0,
    key_hi: u32 = 0,
    keyed: bool = false,
    wrap: i32 = paint.wrap_clamp,
    gamma: f32 = 1,
    channel: ?i32 = null, // ColorChannelFlagsC, M, Y, K
    icm: bool = true,
    cached: bool = false,
};

pub fn GdipCreateImageAttributes(out: PP) callconv(cc) Status {
    return give(out, new(Attributes, .{}) catch return T.OutOfMemory);
}

pub fn GdipCloneImageAttributes(x: P, out: PP) callconv(cc) Status {
    const q = of(Attributes, x) orelse return T.InvalidParameter;
    return give(out, new(Attributes, q.*) catch return T.OutOfMemory);
}

pub fn GdipDisposeImageAttributes(x: P) callconv(cc) Status {
    a.destroy(of(Attributes, x) orelse return T.InvalidParameter);
    return T.Ok;
}

// ColorAdjustType 0 (default) and 1 (bitmap) alike, the rest kept out
pub fn GdipSetImageAttributesColorMatrix(x: P, kind: i32, on: i32, m: ?*const T.ColorMatrix, _: ?*const T.ColorMatrix, flags: i32) callconv(cc) Status {
    const q = of(Attributes, x) orelse return T.InvalidParameter;
    if (kind > 1) return T.Ok;
    if (on == 0) {
        q.matrix = null;
        return T.Ok;
    }
    q.matrix = (m orelse return T.InvalidParameter).*;
    q.gray = flags == 2;
    return T.Ok;
}

pub fn GdipSetImageAttributesColorKeys(x: P, kind: i32, on: i32, lo: T.ARGB, hi: T.ARGB) callconv(cc) Status {
    const q = of(Attributes, x) orelse return T.InvalidParameter;
    if (kind > 1) return T.Ok;
    q.keyed = on != 0;
    q.key_lo = lo;
    q.key_hi = hi;
    return T.Ok;
}

pub fn GdipSetImageAttributesWrapMode(x: P, wrap: i32, _: T.ARGB, _: i32) callconv(cc) Status {
    (of(Attributes, x) orelse return T.InvalidParameter).wrap = wrap;
    return T.Ok;
}

pub fn GdipSetImageAttributesGamma(x: P, kind: i32, on: i32, gamma: f32) callconv(cc) Status {
    const q = of(Attributes, x) orelse return T.InvalidParameter;
    if (kind > 1) return T.Ok;
    q.gamma = if (on != 0) gamma else 1;
    return T.Ok;
}

pub fn GdipResetImageAttributes(x: P, _: i32) callconv(cc) Status {
    (of(Attributes, x) orelse return T.InvalidParameter).* = .{};
    return T.Ok;
}

// Remap tables, thresholds, output channels: kept out (as a type
// they don't apply to)
pub fn GdipSetImageAttributesRemapTable(x: P, _: i32, _: i32, _: u32, _: CP) callconv(cc) Status {
    _ = of(Attributes, x) orelse return T.InvalidParameter;
    return T.Ok;
}

const CP = T.CP;

pub fn GdipSetImageAttributesToIdentity(x: P, kind: i32) callconv(cc) Status {
    const q = of(Attributes, x) orelse return T.InvalidParameter;
    if (kind < 0 or kind > 4) return T.InvalidParameter;
    if (kind > 1) return T.Ok;
    q.matrix = null;
    q.gray = false;
    return T.Ok;
}

pub fn GdipSetImageAttributesOutputChannel(x: P, kind: i32, on: i32, channel: i32) callconv(cc) Status {
    const q = of(Attributes, x) orelse return T.InvalidParameter;
    if (on != 0 and (channel < 0 or channel > 3)) return T.InvalidParameter;
    if (kind > 1) return T.Ok;
    q.channel = if (on != 0) channel else null;
    return T.Ok;
}

// No colour profiles: CMYK by the plain formula
pub fn GdipSetImageAttributesOutputChannelColorProfile(x: P, _: i32, _: i32, _: T.WS) callconv(cc) Status {
    _ = of(Attributes, x) orelse return T.InvalidParameter;
    return T.Ok;
}

pub fn GdipSetImageAttributesICMMode(x: P, on: i32) callconv(cc) Status {
    (of(Attributes, x) orelse return T.InvalidParameter).icm = on != 0;
    return T.Ok;
}

pub fn GdipSetImageAttributesCachedBackground(x: P, on: i32) callconv(cc) Status {
    (of(Attributes, x) orelse return T.InvalidParameter).cached = on != 0;
    return T.Ok;
}

// The palette's colours as drawing would adjust them
pub fn GdipGetImageAttributesAdjustedPalette(x: P, pal: ?*T.ColorPalette, kind: i32) callconv(cc) Status {
    const q = of(Attributes, x) orelse return T.InvalidParameter;
    const p = pal orelse return T.InvalidParameter;
    if (kind < 0 or kind > 4) return T.InvalidParameter;
    if (kind > 1) return T.Ok;
    const e: [*]u32 = @ptrCast(&p.Entries);
    for (e[0..p.Count]) |*c| c.* = paint.unpremul(graphics.adjust(q, paint.premul(c.*)));
    return T.Ok;
}

pub fn GdipSetImageAttributesThreshold(x: P, _: i32, _: i32, _: f32) callconv(cc) Status {
    _ = of(Attributes, x) orelse return T.InvalidParameter;
    return T.Ok;
}

pub fn GdipSetImageAttributesNoOp(x: P, _: i32, _: i32) callconv(cc) Status {
    _ = of(Attributes, x) orelse return T.InvalidParameter;
    return T.Ok;
}

// TestControlForceBilinear 0, NoICM 1, GetBuildNumber 2
pub fn GdipTestControl(control: i32, param: ?*anyopaque) callconv(cc) Status {
    switch (control) {
        0, 1 => return T.Ok,
        2 => {
            const o: *u32 = @ptrCast(@alignCast(param orelse return T.InvalidParameter));
            o.* = 3102;
            return T.Ok;
        },
        else => return T.InvalidParameter,
    }
}

var shlwapi_lib: ?*const zdos.shlwapi_api.Api = null;

// GENERIC_READ or GENERIC_WRITE (made anew); SHLWAPI's file stream
pub fn GdipCreateStreamOnFile(path: T.WS, access: u32, out: PP) callconv(cc) Status {
    const o = out orelse return T.InvalidParameter;
    o.* = null;
    if (path == null) return T.InvalidParameter;
    const mode: u32 = if (access & 0x40000000 != 0) 0x1021 else if (access & 0x80000000 != 0) 0x20 else return T.InvalidParameter;
    if (shlwapi_lib == null) shlwapi_lib = zdos.library(zdos.shlwapi_api.Api, "SHLWAPI") catch null;
    const sh = shlwapi_lib orelse return T.GenericError;
    return switch (sh.SHCreateStreamOnFileW(path, mode, o)) {
        0 => T.Ok,
        @as(i32, @bitCast(@as(u32, 0x8007000E))) => T.OutOfMemory,
        @as(i32, @bitCast(@as(u32, 0x80070057))) => T.InvalidParameter,
        @as(i32, @bitCast(@as(u32, 0x80070002))), @as(i32, @bitCast(@as(u32, 0x80070003))) => T.FileNotFound,
        @as(i32, @bitCast(@as(u32, 0x80070005))) => T.AccessDenied,
        else => T.Win32Error,
    };
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
