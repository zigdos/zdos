// OLEAUT.ZDL's BSTRs, VARIANTs and SAFEARRAYs as automation code uses
// them: a script host's conversions, a grid's dates and numbers, a
// database's byte arrays
const std = @import("std");
const t = @import("../test_util.zig");
const lib = @import("../oleaut.zig").zdos_library;
const o = @import("zdos").ole_api;
const W = t.W;

const VT_I4 = 3;
const VT_R8 = 5;
const VT_DATE = 7;
const VT_BSTR = 8;
const VT_BOOL = 11;
const VT_UI1 = 17;

fn str(s: [*:0]const u16) o.VARIANT {
    return .{ .vt = VT_BSTR, .value = .{ .ptr = @intFromPtr(lib.SysAllocString(s)) } };
}

fn changed(v: *const o.VARIANT, vt: u16) !o.VARIANT {
    var out: o.VARIANT = .{ .vt = 0, .value = .{ .i64 = 0 } };
    try t.eq(@as(i32, 0), lib.VariantChangeType(&out, v, 0, vt));
    try t.eq(vt, out.vt);
    return out;
}

fn r8(v: o.VARIANT) f64 {
    return @bitCast(v.value.i64);
}

test "BSTR: lengths, embedded zeros, compare, concatenate" {
    t.host();
    const b = lib.SysAllocString(W("hello")).?;
    try t.eq(@as(u32, 5), lib.SysStringLen(b));
    try t.eq(@as(u32, 10), lib.SysStringByteLen(b));
    const z = lib.SysAllocStringLen(W("a\x00b"), 3).?;
    try t.eq(@as(u32, 3), lib.SysStringLen(z));
    var cat: o.BSTR = null;
    try t.eq(@as(i32, 0), lib.VarBstrCat(b, lib.SysAllocString(W(" world")), &cat));
    try t.eqW("hello world", cat.?);
    try t.eq(@as(i32, 1), lib.VarBstrCmp(b, lib.SysAllocString(W("HELLO")), 0x409, 1)); // VARCMP_EQ with NORM_IGNORECASE
    try t.eq(@as(u32, 0), lib.SysStringLen(null));
    lib.SysFreeString(b);
    lib.SysFreeString(z);
    lib.SysFreeString(cat);
}

test "VARIANT: numbers, text, booleans" {
    t.host();
    var v: o.VARIANT = .{ .vt = VT_I4, .value = .{ .u32 = 42 } };
    var s = try changed(&v, VT_BSTR);
    try t.eqW("42", @as([*:0]const u16, @ptrFromInt(s.value.ptr)));
    _ = lib.VariantClear(&s);
    v = str(W("3.5"));
    try t.eq(@as(f64, 3.5), r8(try changed(&v, VT_R8)));
    // to an integer: halves to the even one, as Windows
    v = .{ .vt = VT_R8, .value = .{ .i64 = @bitCast(@as(f64, 2.5)) } };
    try t.eq(@as(u32, 2), (try changed(&v, VT_I4)).value.u32);
    v.value.i64 = @bitCast(@as(f64, 3.5));
    try t.eq(@as(u32, 4), (try changed(&v, VT_I4)).value.u32);
    v = str(W("True"));
    try t.eq(@as(u32, 0xFFFF), (try changed(&v, VT_BOOL)).value.u32 & 0xFFFF); // VARIANT_TRUE
    v = str(W("12abc"));
    var out: o.VARIANT = .{ .vt = 0, .value = .{ .i64 = 0 } };
    try t.eq(@as(u32, 0x80020005), @as(u32, @bitCast(lib.VariantChangeType(&out, &v, 0, VT_I4)))); // DISP_E_TYPEMISMATCH
    var b: o.BSTR = null;
    try t.eq(@as(i32, 0), lib.VarBstrFromR8(0.1, 0x409, 0, &b));
    try t.eqW("0.1", b.?);
}

test "VARIANT: dates" {
    t.host();
    var d: f64 = 0;
    try t.eq(@as(i32, 0), lib.VarDateFromStr(W("2024-06-15 13:45:30"), 0x409, 0, &d));
    var st: o.SYSTEMTIME = undefined;
    try t.ok(lib.VariantTimeToSystemTime(d, &st));
    try t.eq(@as(u16, 2024), st.wYear);
    try t.eq(@as(u16, 15), st.wDay);
    try t.eq(@as(u16, 13), st.wHour);
    try t.eq(@as(u16, 30), st.wSecond);
    var v: o.VARIANT = .{ .vt = VT_DATE, .value = .{ .i64 = @bitCast(@as(f64, 2.5)) } }; // 1900-01-01 12:00
    const s = try changed(&v, VT_BSTR);
    try t.eqW("1/1/1900 12:00:00 PM", @as([*:0]const u16, @ptrFromInt(s.value.ptr)));
}

test "SAFEARRAY: a grid and a byte vector" {
    t.host();
    const bounds = [2]o.SAFEARRAYBOUND{ .{ .cElements = 3, .lLbound = 1 }, .{ .cElements = 2, .lLbound = 0 } };
    const sa = lib.SafeArrayCreate(VT_I4, 2, &bounds).?;
    try t.eq(@as(u32, 2), lib.SafeArrayGetDim(sa));
    var ub: i32 = 0;
    try t.eq(@as(i32, 0), lib.SafeArrayGetUBound(sa, 1, &ub));
    try t.eq(@as(i32, 3), ub);
    const at = [2]i32{ 2, 1 };
    var x: i32 = 77;
    try t.eq(@as(i32, 0), lib.SafeArrayPutElement(sa, &at, &x));
    x = 0;
    try t.eq(@as(i32, 0), lib.SafeArrayGetElement(sa, &at, &x));
    try t.eq(@as(i32, 77), x);
    const out = [2]i32{ 4, 0 };
    try t.eq(@as(u32, 0x8002000B), @as(u32, @bitCast(lib.SafeArrayGetElement(sa, &out, &x)))); // DISP_E_BADINDEX
    try t.eq(@as(i32, 0), lib.SafeArrayDestroy(sa));
    const bytes = lib.SafeArrayCreateVector(VT_UI1, 0, 4).?;
    var data: ?*anyopaque = null;
    try t.eq(@as(i32, 0), lib.SafeArrayAccessData(bytes, &data));
    @memcpy(@as([*]u8, @ptrCast(data.?))[0..4], "ZDOS");
    try t.eq(@as(i32, 0), lib.SafeArrayUnaccessData(bytes));
    var copy: ?*o.SAFEARRAY = null;
    try t.eq(@as(i32, 0), lib.SafeArrayCopy(bytes, &copy));
    const i = [1]i32{3};
    var c: u8 = 0;
    _ = lib.SafeArrayGetElement(copy, &i, &c);
    try t.eq(@as(u8, 'S'), c);
    _ = lib.SafeArrayDestroy(bytes);
    _ = lib.SafeArrayDestroy(copy);
}
