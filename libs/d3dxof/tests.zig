// Host tests of .x files (zig build test)
const std = @import("std");
const xf = @import("file.zig");
const a = std.testing.allocator;

const sample =
    \\xof 0302txt 0064
    \\// a triangle
    \\Material red { 1.0;0.0;0.0;1.0;; 5.0; 1.0;1.0;1.0;; 0.0;0.0;0.0;; TextureFilename { "a\\b.bmp"; } }
    \\Frame Arm_01 {
    \\ FrameTransformMatrix { 1,0,0,0, 0,1,0,0, 0,0,1,0, 2,3,4,1;; }
    \\ Mesh { 3; 0.0;0.0;0.0;, 1.0;0.0;0.0;, 0.0;1.5;0.0;; 1; 3;0,1,2;;
    \\  MeshMaterialList { 1; 1; 0;; {red} } }
    \\}
    \\AnimationSet { Animation { {Arm-01} AnimationKey { 2; 2; 0;3;0.0,0.0,0.0;;, 10;3;1.0,2.0,3.0;;; } } }
;

fn check(f: *const xf.File) !void {
    const e = std.testing.expectEqual;
    try e(@as(usize, 3), f.objects.items.len);
    try std.testing.expectEqualStrings("a\\b.bmp", f.objects.items[0].children[0].object.string(0));
    const mesh = f.objects.items[1].children[1].object;
    try e(@as(f32, 1.5), mesh.f(mesh.member("vertices").? + 28));
    try e(@as(u32, 2), mesh.u(mesh.member("faces").? + 12));
    try std.testing.expect(mesh.children[0].object.children[0].object == f.objects.items[0]);
    const an = f.objects.items[2].children[0].object;
    try std.testing.expect(an.children[0].reference and an.children[0].object == f.objects.items[1]);
    try e(@as(f32, 3), an.children[1].object.f(8 + 20 + 16));
}

test "text read, written in either form, read again" {
    var f = xf.File.init(a);
    defer f.deinit();
    try f.read(xf.standard);
    try f.read(sample);
    try check(&f);
    for ([2]bool{ false, true }) |binary| {
        var w: xf.Writer = .{ .a = a, .binary = binary };
        defer w.out.deinit(a);
        try w.header();
        for (f.templates.items) |t| try w.template(t);
        for (f.objects.items) |o| try w.object(&f, o);
        var g = xf.File.init(a);
        defer g.deinit();
        g.read(w.out.items) catch |e| {
            std.debug.print("binary {}, line {d}: {s}\n", .{ binary, g.line, @errorName(e) });
            return e;
        };
        try std.testing.expectEqual(f.templates.items.len, g.templates.items.len);
        try check(&g);
    }
}

test "compressed, its second block looking back into the first" {
    const text = sample[16..];
    const half = 300;
    var packed_: std.ArrayListUnmanaged(u8) = .empty;
    defer packed_.deinit(a);
    try packed_.appendSlice(a, "xof 0302tzip0064");
    try packed_.appendSlice(a, std.mem.asBytes(&@as(u32, @intCast(text.len + 16))));
    for ([2][]const u8{ text[0..half], text[half..] }) |part| {
        // stored deflate blocks:
        try packed_.appendSlice(a, std.mem.asBytes(&@as(u16, @intCast(part.len))));
        try packed_.appendSlice(a, std.mem.asBytes(&@as(u16, @intCast(part.len + 7))));
        try packed_.appendSlice(a, "CK\x01");
        try packed_.appendSlice(a, std.mem.asBytes(&@as(u16, @intCast(part.len))));
        try packed_.appendSlice(a, std.mem.asBytes(&~@as(u16, @intCast(part.len))));
        try packed_.appendSlice(a, part);
    }
    var f = xf.File.init(a);
    defer f.deinit();
    try f.read(xf.standard);
    try f.read(packed_.items);
    try check(&f);
}

test "broken files give errors" {
    for (0..sample.len) |n| {
        var f = xf.File.init(a);
        defer f.deinit();
        try f.read(xf.standard);
        f.read(sample[0..n]) catch {};
    }
}
