// USER.ZDL's rectangles and characters as programs use them: a paint
// handler's clipping and layout, an editor's case changes and word
// moves, a console program's OEM text
const std = @import("std");
const t = @import("../test_util.zig");
const lib = @import("../user.zig").zdos_library;
const RECT = @import("zdos").win32.RECT;
const W = t.W;

fn r(l: i32, tp: i32, rt: i32, b: i32) RECT {
    return .{ .left = l, .top = tp, .right = rt, .bottom = b };
}

fn same(want: RECT, got: RECT) !void {
    if (want.left != got.left or want.top != got.top or want.right != got.right or want.bottom != got.bottom) {
        std.debug.print("want {any}, got {any}\n", .{ want, got });
        return error.TestExpectedEqual;
    }
}

test "rectangles: clipping and layout" {
    var o: RECT = undefined;
    try t.ok(lib.IntersectRect(&o, &r(0, 0, 10, 10), &r(5, 5, 20, 20)));
    try same(r(5, 5, 10, 10), o);
    // apart: false and an empty rectangle
    try t.no(lib.IntersectRect(&o, &r(0, 0, 10, 10), &r(10, 0, 20, 10)));
    try same(r(0, 0, 0, 0), o);
    try t.ok(lib.UnionRect(&o, &r(0, 0, 10, 10), &r(5, 5, 20, 20)));
    try same(r(0, 0, 20, 20), o);
    // an empty one counts for nothing:
    try t.ok(lib.UnionRect(&o, &r(3, 3, 3, 9), &r(5, 5, 20, 20)));
    try same(r(5, 5, 20, 20), o);
    // a whole side taken off; else the first unchanged:
    try t.ok(lib.SubtractRect(&o, &r(0, 0, 10, 10), &r(5, -1, 11, 11)));
    try same(r(0, 0, 5, 10), o);
    _ = lib.SubtractRect(&o, &r(0, 0, 10, 10), &r(5, 5, 11, 11));
    try same(r(0, 0, 10, 10), o);
    // right and bottom outside:
    try t.ok(lib.PtInRect(&r(0, 0, 10, 10), .{ .x = 9, .y = 9 }));
    try t.no(lib.PtInRect(&r(0, 0, 10, 10), .{ .x = 10, .y = 5 }));
    try t.ok(lib.IsRectEmpty(&r(0, 0, 0, 5)));
    try t.ok(lib.IsRectEmpty(&r(5, 0, 2, 5)));
    o = r(10, 10, 20, 20);
    _ = lib.InflateRect(&o, 2, -3);
    try same(r(8, 13, 22, 17), o);
    _ = lib.OffsetRect(&o, -8, 1);
    try same(r(0, 14, 14, 18), o);
    try t.ok(lib.EqualRect(&o, &r(0, 14, 14, 18)));
}

test "characters: case, classes, moving" {
    var b = t.buf("Grüße, World 1");
    try t.eq(@as(u32, 14), lib.CharUpperBuffW(&b, 14));
    try t.eqW("GRÜßE, WORLD 1", &b); // ß has no one-letter capital
    _ = lib.CharLowerW(&b);
    try t.eqW("grüße, world 1", &b);
    // one character in the pointer's low word, as old programs pass it:
    const up = @intFromPtr(lib.CharUpperW(@ptrFromInt('b')));
    try t.eq(@as(usize, 'B'), up);
    try t.ok(lib.IsCharAlphaW(0xE9)); // é
    try t.no(lib.IsCharAlphaW('1'));
    try t.ok(lib.IsCharAlphaNumericW('1'));
    try t.ok(lib.IsCharUpperW('Q'));
    try t.ok(lib.IsCharLowerW(0xFC)); // ü
    const s = W("ab");
    try t.ok(lib.CharNextW(s) == s + 1);
    try t.ok(lib.CharNextW(s + 2) == s + 2); // at the end: stays
    try t.ok(lib.CharPrevW(s, s) == s);
}

test "characters: OEM text for the console" {
    var out: [8]u8 = undefined;
    _ = lib.CharToOemBuffW(W("é£"), &out, 2);
    try t.eq(@as(u8, 0x82), out[0]); // code page 437's
    try t.eq(@as(u8, 0x9C), out[1]);
}
