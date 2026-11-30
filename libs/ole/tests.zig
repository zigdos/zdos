// OLE.ZDL's GUIDs, task memory and Windows Runtime strings as programs
// use them: a component's CLSID in the registry's text form, a
// shell call's returned string, a UWP-style API's HSTRING
const std = @import("std");
const t = @import("../test_util.zig");
const lib = @import("../ole.zig").zdos_library;
const o = @import("zdos").ole_api;
const W = t.W;

const IUnknown: o.GUID = .{ .Data1 = 0, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };

test "GUIDs: text and back" {
    t.host();
    var s: [40]u16 = undefined;
    try t.eq(@as(i32, 39), lib.StringFromGUID2(&IUnknown, &s, 40));
    try t.eqW("{00000000-0000-0000-C000-000000000046}", &s);
    try t.eq(@as(i32, 0), lib.StringFromGUID2(&IUnknown, &s, 38)); // too short
    var g: o.GUID = undefined;
    try t.eq(@as(i32, 0), lib.CLSIDFromString(W("{6b29fc40-ca47-1067-b31d-00dd010662da}"), &g));
    try t.eq(@as(u32, 0x6B29FC40), g.Data1);
    try t.eq(@as(u8, 0xDA), g.Data4[7]);
    try t.eq(@as(u32, 0x800401F3), @as(u32, @bitCast(lib.CLSIDFromString(W("{6b29fc40-nothex}"), &g)))); // CO_E_CLASSSTRING
    try t.eq(@as(i32, 0), lib.UuidFromStringA("6B29FC40-CA47-1067-B31D-00DD010662DA", &g)); // RPC_S_OK, no braces
    try t.ok(lib.IsEqualGUID(&g, &g));
}

test "task memory: alloc, grow, free" {
    t.host();
    const p: [*]u8 = @ptrCast(lib.CoTaskMemAlloc(16).?);
    @memcpy(p[0..5], "hello");
    const q: [*]u8 = @ptrCast(lib.CoTaskMemRealloc(p, 4096).?);
    try t.eqA("hello", @as([*:0]const u8, @ptrCast(&[_]u8{ q[0], q[1], q[2], q[3], q[4], 0 })));
    lib.CoTaskMemFree(q);
    lib.CoTaskMemFree(null);
}

test "HSTRING: made, joined, compared" {
    t.host();
    var a: o.HSTRING = null;
    var b: o.HSTRING = null;
    try t.eq(@as(i32, 0), lib.WindowsCreateString(W("Zig"), 3, &a));
    try t.eq(@as(i32, 0), lib.WindowsCreateString(W("DOS"), 3, &b));
    var ab: o.HSTRING = null;
    try t.eq(@as(i32, 0), lib.WindowsConcatString(a, b, &ab));
    var n: u32 = 0;
    try t.eqW("ZigDOS", lib.WindowsGetStringRawBuffer(ab, &n));
    try t.eq(@as(u32, 6), n);
    var order: i32 = 0;
    try t.eq(@as(i32, 0), lib.WindowsCompareStringOrdinal(a, b, &order));
    try t.eq(@as(i32, 1), order); // 'Z' after 'D'
    try t.ok(lib.WindowsIsStringEmpty(null));
    _ = lib.WindowsDeleteString(a);
    _ = lib.WindowsDeleteString(b);
    _ = lib.WindowsDeleteString(ab);
}
