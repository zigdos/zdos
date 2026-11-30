// GDI.ZDL's regions as a window manager and a paint program use them:
// what needs painting, joined, cut and hit-tested
const std = @import("std");
const t = @import("../test_util.zig");
const lib = @import("../gdi.zig").zdos_library;
const RECT = @import("zdos").win32.RECT;

const NULLREGION = 1;
const SIMPLEREGION = 2;
const COMPLEXREGION = 3;

fn box(h: anytype) !RECT {
    var r: RECT = undefined;
    _ = lib.GetRgnBox(h, &r);
    return r;
}

test "regions: union, intersection, difference, hits" {
    t.host();
    const a = lib.CreateRectRgn(0, 0, 10, 10);
    const b = lib.CreateRectRgn(5, 5, 15, 15);
    const out = lib.CreateRectRgn(0, 0, 0, 0);
    var empty: RECT = undefined;
    try t.eq(@as(i32, NULLREGION), lib.GetRgnBox(out, &empty));
    try t.eq(@as(i32, COMPLEXREGION), lib.CombineRgn(out, a, b, 2)); // RGN_OR
    const u = try box(out);
    try t.eq(@as(i32, 15), u.right);
    try t.ok(lib.PtInRegion(out, 12, 12));
    try t.no(lib.PtInRegion(out, 12, 2));
    try t.eq(@as(i32, SIMPLEREGION), lib.CombineRgn(out, a, b, 1)); // RGN_AND
    const i = try box(out);
    try t.eq(@as(i32, 5), i.left);
    try t.eq(@as(i32, 10), i.bottom);
    try t.eq(@as(i32, COMPLEXREGION), lib.CombineRgn(out, a, b, 4)); // RGN_DIFF
    try t.no(lib.PtInRegion(out, 7, 7));
    try t.ok(lib.PtInRegion(out, 2, 7));
    try t.eq(@as(i32, NULLREGION), lib.CombineRgn(out, a, a, 4)); // all cut away
    const c = lib.CreateRectRgn(0, 0, 10, 10);
    try t.ok(lib.EqualRgn(a, c));
    try t.eq(@as(i32, SIMPLEREGION), lib.OffsetRgn(c, 3, 4));
    try t.eq(@as(i32, 13), (try box(c)).right);
    try t.no(lib.EqualRgn(a, c));
    const e = lib.CreateEllipticRgn(0, 0, 20, 20);
    try t.ok(lib.PtInRegion(e, 10, 10));
    try t.no(lib.PtInRegion(e, 1, 1)); // the corner outside the circle
    try t.eq(@as(i32, 20), (try box(e)).right);
    const rr = lib.CreateRoundRectRgn(0, 0, 20, 20, 10, 10);
    try t.no(lib.PtInRegion(rr, 0, 0));
    try t.ok(lib.PtInRegion(rr, 10, 0));
    try t.ok(lib.PtInRegion(rr, 0, 10));
    for ([_]@TypeOf(a){ a, b, out, c, e, rr }) |h| _ = lib.DeleteObject(h);
}
