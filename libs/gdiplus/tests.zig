// GDIPLUS.ZDL as a program draws off screen: a bitmap in memory, a
// brush, a rectangle, its pixels read back; matrices and a path
const std = @import("std");
const t = @import("../test_util.zig");
const lib = @import("../gdiplus.zig").zdos_library;

const PixelFormat32bppARGB = 0x26200A;

test "a bitmap drawn on, read back" {
    t.host();
    var token: usize = 0;
    const input = extern struct { version: u32 = 1, callback: ?*anyopaque = null, no_thread: i32 = 0, no_codecs: i32 = 0 }{};
    try t.eq(@as(i32, 0), lib.GdiplusStartup(&token, @ptrCast(&input), null));
    var bm: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.GdipCreateBitmapFromScan0(16, 16, 0, PixelFormat32bppARGB, null, @ptrCast(&bm)));
    var g: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.GdipGetImageGraphicsContext(@ptrCast(bm), @ptrCast(&g)));
    var brush: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.GdipCreateSolidFill(0xFF00C000, @ptrCast(&brush)));
    try t.eq(@as(i32, 0), lib.GdipFillRectangleI(@ptrCast(g), @ptrCast(brush), 2, 2, 4, 4));
    var c: u32 = 0;
    try t.eq(@as(i32, 0), lib.GdipBitmapGetPixel(@ptrCast(bm), 3, 3, &c));
    try t.eq(@as(u32, 0xFF00C000), c);
    _ = lib.GdipBitmapGetPixel(@ptrCast(bm), 10, 10, &c);
    try t.eq(@as(u32, 0), c); // still clear
    try t.eq(@as(i32, 0), lib.GdipBitmapSetPixel(@ptrCast(bm), 10, 10, 0x80FF0000));
    _ = lib.GdipBitmapGetPixel(@ptrCast(bm), 10, 10, &c);
    try t.eq(@as(u32, 0x80FF0000), c);
    var width: u32 = 0;
    try t.eq(@as(i32, 0), lib.GdipGetImageWidth(@ptrCast(bm), &width));
    try t.eq(@as(u32, 16), width);
    _ = lib.GdipDeleteGraphics(@ptrCast(g));
}

test "matrices and a path" {
    t.host();
    var m: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.GdipCreateMatrix2(2, 0, 0, 2, 10, 20, @ptrCast(&m)));
    var p = [1][2]f32{.{ 1, 1 }};
    try t.eq(@as(i32, 0), lib.GdipTransformMatrixPoints(@ptrCast(m), @ptrCast(&p), 1));
    try t.eq(@as(f32, 12), p[0][0]);
    try t.eq(@as(f32, 22), p[0][1]);
    try t.eq(@as(i32, 0), lib.GdipInvertMatrix(@ptrCast(m)));
    _ = lib.GdipTransformMatrixPoints(@ptrCast(m), @ptrCast(&p), 1);
    try t.eq(@as(f32, 1), p[0][0]);
    var path: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.GdipCreatePath(0, @ptrCast(&path)));
    try t.eq(@as(i32, 0), lib.GdipAddPathRectangleI(@ptrCast(path), 5, 6, 10, 20));
    var b: [4]f32 = undefined;
    try t.eq(@as(i32, 0), lib.GdipGetPathWorldBounds(@ptrCast(path), @ptrCast(&b), null, null));
    try t.eq([4]f32{ 5, 6, 10, 20 }, b);
    var inside: i32 = 0;
    try t.eq(@as(i32, 0), lib.GdipIsVisiblePathPointI(@ptrCast(path), 8, 10, null, &inside));
    try t.ok(inside);
}

test "a path iterator: subpaths, types, markers" {
    t.host();
    var path: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.GdipCreatePath(0, @ptrCast(&path)));
    _ = lib.GdipAddPathLine(@ptrCast(path), 0, 0, 10, 0);
    _ = lib.GdipSetPathMarker(@ptrCast(path));
    _ = lib.GdipStartPathFigure(@ptrCast(path));
    _ = lib.GdipAddPathBezier(@ptrCast(path), 0, 10, 5, 15, 10, 15, 15, 10);
    _ = lib.GdipClosePathFigure(@ptrCast(path));
    var it: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.GdipCreatePathIter(@ptrCast(&it), @ptrCast(path)));
    var n: i32 = 0;
    var s: i32 = 0;
    var e: i32 = 0;
    var closed: i32 = 0;
    var kind: u8 = 0;
    _ = lib.GdipPathIterGetCount(@ptrCast(it), &n);
    try t.eq(@as(i32, 6), n);
    _ = lib.GdipPathIterGetSubpathCount(@ptrCast(it), &n);
    try t.eq(@as(i32, 2), n);
    _ = lib.GdipPathIterHasCurve(@ptrCast(it), &n);
    try t.eq(@as(i32, 1), n);
    // the line, then the closed Bézier:
    _ = lib.GdipPathIterNextSubpath(@ptrCast(it), &n, &s, &e, &closed);
    try t.eq([4]i32{ 2, 0, 1, 0 }, .{ n, s, e, closed });
    _ = lib.GdipPathIterNextPathType(@ptrCast(it), &n, &kind, &s, &e);
    try t.eq([3]i32{ 2, 0, 1 }, .{ n, s, e });
    try t.eq(@as(u8, 1), kind);
    _ = lib.GdipPathIterNextPathType(@ptrCast(it), &n, &kind, &s, &e);
    try t.eq(@as(i32, 0), n);
    _ = lib.GdipPathIterNextSubpath(@ptrCast(it), &n, &s, &e, &closed);
    try t.eq([4]i32{ 4, 2, 5, 1 }, .{ n, s, e, closed });
    _ = lib.GdipPathIterNextPathType(@ptrCast(it), &n, &kind, &s, &e);
    try t.eq([3]i32{ 4, 2, 5 }, .{ n, s, e });
    try t.eq(@as(u8, 3), kind);
    _ = lib.GdipPathIterNextSubpath(@ptrCast(it), &n, &s, &e, &closed);
    try t.eq(@as(i32, 0), n);
    // the marker splits after the line's end:
    _ = lib.GdipPathIterNextMarker(@ptrCast(it), &n, &s, &e);
    try t.eq([3]i32{ 2, 0, 1 }, .{ n, s, e });
    _ = lib.GdipPathIterNextMarker(@ptrCast(it), &n, &s, &e);
    try t.eq([3]i32{ 4, 2, 5 }, .{ n, s, e });
    _ = lib.GdipPathIterNextMarker(@ptrCast(it), &n, &s, &e);
    try t.eq(@as(i32, 0), n);
    try t.eq(@as(i32, 0), lib.GdipPathIterRewind(@ptrCast(it)));
    var part: ?*anyopaque = null;
    _ = lib.GdipCreatePath(0, @ptrCast(&part));
    _ = lib.GdipPathIterNextMarkerPath(@ptrCast(it), &n, @ptrCast(part));
    _ = lib.GdipGetPointCount(@ptrCast(part), &s);
    try t.eq(@as(i32, 2), s);
    var pts: [10][2]f32 = undefined;
    var types: [10]u8 = undefined;
    _ = lib.GdipPathIterEnumerate(@ptrCast(it), &n, @ptrCast(&pts), &types, 10);
    try t.eq(@as(i32, 6), n);
    try t.eq([6]u8{ 0, 0x21, 0, 3, 3, 0x83 }, types[0..6].*);
    _ = lib.GdipPathIterCopyData(@ptrCast(it), &n, @ptrCast(&pts), &types, 4, 5);
    try t.eq(@as(i32, 2), n);
    try t.eq([2]f32{ 15, 10 }, pts[1]);
    _ = lib.GdipDeletePath(@ptrCast(part));
    try t.eq(@as(i32, 0), lib.GdipDeletePathIter(@ptrCast(it)));
    _ = lib.GdipDeletePath(@ptrCast(path));
}

test "custom caps kept, a pen's copy given back" {
    t.host();
    var arrow: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.GdipCreateAdjustableArrowCap(4, 8, 1, @ptrCast(&arrow)));
    var f: f32 = 0;
    var v: i32 = 0;
    _ = lib.GdipGetAdjustableArrowCapHeight(@ptrCast(arrow), &f);
    try t.eq(@as(f32, 4), f);
    _ = lib.GdipSetAdjustableArrowCapWidth(@ptrCast(arrow), 2);
    _ = lib.GdipGetAdjustableArrowCapWidth(@ptrCast(arrow), &f);
    try t.eq(@as(f32, 2), f);
    _ = lib.GdipSetAdjustableArrowCapMiddleInset(@ptrCast(arrow), 1.5);
    _ = lib.GdipGetAdjustableArrowCapMiddleInset(@ptrCast(arrow), &f);
    try t.eq(@as(f32, 1.5), f);
    _ = lib.GdipGetAdjustableArrowCapFillState(@ptrCast(arrow), &v);
    try t.eq(@as(i32, 1), v);
    _ = lib.GdipGetCustomLineCapType(@ptrCast(arrow), &v);
    try t.eq(@as(i32, 1), v);
    var shape: ?*anyopaque = null;
    _ = lib.GdipCreatePath(0, @ptrCast(&shape));
    _ = lib.GdipAddPathRectangle(@ptrCast(shape), -1, -1, 2, 2);
    var cap: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.GdipCreateCustomLineCap(@ptrCast(shape), null, 2, 0.5, @ptrCast(&cap)));
    _ = lib.GdipSetCustomLineCapStrokeCaps(@ptrCast(cap), 1, 3);
    _ = lib.GdipSetCustomLineCapStrokeJoin(@ptrCast(cap), 2);
    _ = lib.GdipSetCustomLineCapWidthScale(@ptrCast(cap), 3);
    var copy: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.GdipCloneCustomLineCap(@ptrCast(cap), @ptrCast(&copy)));
    var c1: i32 = 0;
    var c2: i32 = 0;
    _ = lib.GdipGetCustomLineCapStrokeCaps(@ptrCast(copy), &c1, &c2);
    try t.eq([2]i32{ 1, 3 }, .{ c1, c2 });
    _ = lib.GdipGetCustomLineCapStrokeJoin(@ptrCast(copy), &v);
    try t.eq(@as(i32, 2), v);
    _ = lib.GdipGetCustomLineCapBaseCap(@ptrCast(copy), &v);
    try t.eq(@as(i32, 2), v);
    _ = lib.GdipGetCustomLineCapBaseInset(@ptrCast(copy), &f);
    try t.eq(@as(f32, 0.5), f);
    _ = lib.GdipGetCustomLineCapWidthScale(@ptrCast(copy), &f);
    try t.eq(@as(f32, 3), f);
    _ = lib.GdipGetCustomLineCapType(@ptrCast(copy), &v);
    try t.eq(@as(i32, 0), v);
    var pen: ?*anyopaque = null;
    _ = lib.GdipCreatePen1(0xFF000000, 2, 0, @ptrCast(&pen));
    try t.eq(@as(i32, 0), lib.GdipSetPenCustomEndCap(@ptrCast(pen), @ptrCast(arrow)));
    _ = lib.GdipGetPenEndCap(@ptrCast(pen), &v);
    try t.eq(@as(i32, 0xFF), v); // LineCapCustom
    var got: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.GdipGetPenCustomEndCap(@ptrCast(pen), @ptrCast(&got)));
    _ = lib.GdipGetAdjustableArrowCapWidth(@ptrCast(got), &f);
    try t.eq(@as(f32, 2), f);
    var none: ?*anyopaque = @ptrCast(&v);
    _ = lib.GdipGetPenCustomStartCap(@ptrCast(pen), @ptrCast(&none));
    try t.ok(none == null);
    _ = lib.GdipSetPenEndCap(@ptrCast(pen), 2);
    _ = lib.GdipGetPenCustomEndCap(@ptrCast(pen), @ptrCast(&none));
    try t.ok(none == null);
    inline for (.{ arrow, cap, copy, got }) |x| try t.eq(@as(i32, 0), lib.GdipDeleteCustomLineCap(@ptrCast(x)));
    _ = lib.GdipDeletePen(@ptrCast(pen));
    _ = lib.GdipDeletePath(@ptrCast(shape));
}

test "a histogram, a format converted" {
    t.host();
    var bm: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.GdipCreateBitmapFromScan0(2, 2, 0, PixelFormat32bppARGB, null, @ptrCast(&bm)));
    _ = lib.GdipBitmapSetPixel(@ptrCast(bm), 0, 0, 0xFF102030);
    _ = lib.GdipBitmapSetPixel(@ptrCast(bm), 1, 0, 0xFF102030);
    _ = lib.GdipBitmapSetPixel(@ptrCast(bm), 0, 1, 0xFF102030);
    _ = lib.GdipBitmapSetPixel(@ptrCast(bm), 1, 1, 0xFFFFFFFF);
    var size: u32 = 0;
    _ = lib.GdipBitmapGetHistogramSize(0, &size);
    try t.eq(@as(u32, 256), size);
    var ch: [4][256]u32 = undefined;
    try t.eq(@as(i32, 0), lib.GdipBitmapGetHistogram(@ptrCast(bm), 0, 256, &ch[0], &ch[1], &ch[2], &ch[3]));
    try t.eq(@as(u32, 4), ch[0][0xFF]);
    try t.eq([2]u32{ 3, 1 }, .{ ch[1][0x10], ch[1][0xFF] });
    try t.eq([2]u32{ 3, 1 }, .{ ch[3][0x30], ch[3][0xFF] });
    try t.eq(@as(i32, 0), lib.GdipBitmapGetHistogram(@ptrCast(bm), 3, 256, &ch[0], null, null, null));
    try t.eq(@as(u32, 1), ch[0][254]);
    // black and white, nearest:
    try t.eq(@as(i32, 0), lib.GdipBitmapConvertFormat(@ptrCast(bm), 0x30101, 0, 2, null, 0));
    var format: i32 = 0;
    _ = lib.GdipGetImagePixelFormat(@ptrCast(bm), &format);
    try t.eq(@as(i32, 0x30101), format);
    var c: u32 = 0;
    _ = lib.GdipBitmapGetPixel(@ptrCast(bm), 0, 0, &c);
    try t.eq(@as(u32, 0xFF000000), c);
    _ = lib.GdipBitmapGetPixel(@ptrCast(bm), 1, 1, &c);
    try t.eq(@as(u32, 0xFFFFFFFF), c);
    var pal: extern struct { flags: u32, count: u32, e: [256]u32 } = undefined;
    try t.eq(@as(i32, 0), lib.GdipInitializePalette(@ptrCast(&pal), 9, 0, 0, null));
    try t.eq(@as(u32, 256), pal.count);
    _ = lib.GdipDisposeImage(@ptrCast(bm));
}
