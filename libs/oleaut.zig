// OLEAUT.ZDL: OLE Automation (oleaut32's): BSTRs, VARIANTs and
// their changes, safe arrays, type libraries (oleaut/).
// One copy per program; BSTRs in the program's heap with KERNEL's
// block header, as OLE.ZDL's PROPVARIANTs keep them.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const o = zdos.ole_api;
const Api = zdos.oleaut_api.Api;
const VARIANT = o.VARIANT;
const BSTR = o.BSTR;
const HRESULT = o.HRESULT;

comptime {
    _ = zdos;
    zdos.win32.checkExports(Api, @embedFile("oleaut/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

const cc = zdos.win32.cc;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(10000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| @field(t, f.name) = &@field(@This(), f.name);
    break :blk t;
};

// THE PARTS (their functions in the table by these names)
const variant = @import("oleaut/variant.zig");
const safearray = @import("oleaut/safearray.zig");
const typelib = @import("oleaut/typelib.zig");
pub const VariantCopyInd = variant.VariantCopyInd;
pub const VariantTimeToSystemTime = variant.VariantTimeToSystemTime;
pub const SystemTimeToVariantTime = variant.SystemTimeToVariantTime;
pub const DosDateTimeToVariantTime = variant.DosDateTimeToVariantTime;
pub const VariantTimeToDosDateTime = variant.VariantTimeToDosDateTime;
pub const VariantChangeTypeEx = variant.VariantChangeTypeEx;
pub const VariantChangeType = variant.VariantChangeType;
pub const VarI4FromStr = variant.VarI4FromStr;
pub const VarR8FromStr = variant.VarR8FromStr;
pub const VarBoolFromStr = variant.VarBoolFromStr;
pub const VarCyFromStr = variant.VarCyFromStr;
pub const VarCyFromR8 = variant.VarCyFromR8;
pub const VarCyFromI4 = variant.VarCyFromI4;
pub const VarR8FromCy = variant.VarR8FromCy;
pub const VarI4FromCy = variant.VarI4FromCy;
pub const VarDateFromStr = variant.VarDateFromStr;
pub const VarBstrFromBool = variant.VarBstrFromBool;
pub const VarBstrFromCy = variant.VarBstrFromCy;
pub const VarBstrFromDate = variant.VarBstrFromDate;
pub const VarBstrFromR8 = variant.VarBstrFromR8;
pub const VarBstrFromI4 = variant.VarBstrFromI4;
pub const VarBstrCmp = variant.VarBstrCmp;
pub const VarBstrCat = variant.VarBstrCat;
pub const VarNeg = variant.VarNeg;
pub const VarNot = variant.VarNot;
pub const DispGetIDsOfNames = variant.DispGetIDsOfNames;
pub const DispInvoke = variant.DispInvoke;
pub const RegisterActiveObject = variant.RegisterActiveObject;
pub const RevokeActiveObject = variant.RevokeActiveObject;
pub const GetActiveObject = variant.GetActiveObject;
pub const OleCreatePropertyFrame = variant.OleCreatePropertyFrame;
pub const SafeArrayAllocDescriptor = safearray.SafeArrayAllocDescriptor;
pub const SafeArrayAllocDescriptorEx = safearray.SafeArrayAllocDescriptorEx;
pub const SafeArrayAllocData = safearray.SafeArrayAllocData;
pub const SafeArrayCreate = safearray.SafeArrayCreate;
pub const SafeArrayCreateEx = safearray.SafeArrayCreateEx;
pub const SafeArrayCreateVector = safearray.SafeArrayCreateVector;
pub const SafeArrayCreateVectorEx = safearray.SafeArrayCreateVectorEx;
pub const SafeArrayDestroyData = safearray.SafeArrayDestroyData;
pub const SafeArrayDestroyDescriptor = safearray.SafeArrayDestroyDescriptor;
pub const SafeArrayDestroy = safearray.SafeArrayDestroy;
pub const SafeArrayGetDim = safearray.SafeArrayGetDim;
pub const SafeArrayGetElemsize = safearray.SafeArrayGetElemsize;
pub const SafeArrayGetLBound = safearray.SafeArrayGetLBound;
pub const SafeArrayGetUBound = safearray.SafeArrayGetUBound;
pub const SafeArrayLock = safearray.SafeArrayLock;
pub const SafeArrayUnlock = safearray.SafeArrayUnlock;
pub const SafeArrayAccessData = safearray.SafeArrayAccessData;
pub const SafeArrayUnaccessData = safearray.SafeArrayUnaccessData;
pub const SafeArrayPtrOfIndex = safearray.SafeArrayPtrOfIndex;
pub const SafeArrayGetElement = safearray.SafeArrayGetElement;
pub const SafeArrayPutElement = safearray.SafeArrayPutElement;
pub const SafeArrayCopyData = safearray.SafeArrayCopyData;
pub const SafeArrayCopy = safearray.SafeArrayCopy;
pub const SafeArrayRedim = safearray.SafeArrayRedim;
pub const SafeArrayGetVartype = safearray.SafeArrayGetVartype;
pub const SafeArraySetIID = safearray.SafeArraySetIID;
pub const SafeArrayGetIID = safearray.SafeArrayGetIID;
pub const LoadTypeLibEx = typelib.LoadTypeLibEx;
pub const LoadTypeLib = typelib.LoadTypeLib;
pub const LoadRegTypeLib = typelib.LoadRegTypeLib;
pub const RegisterTypeLib = typelib.RegisterTypeLib;
pub const UnRegisterTypeLib = typelib.UnRegisterTypeLib;
pub const QueryPathOfRegTypeLib = typelib.QueryPathOfRegTypeLib;

const S_OK = zdos.win32.S_OK;
const E_OUTOFMEMORY = zdos.win32.E_OUTOFMEMORY;
const DISP_E_BADVARTYPE: HRESULT = @bitCast(@as(u32, 0x80020008));

fn M() *const abi.MemoryApi {
    return zdos.table().memory;
}

const header = 16;

pub fn alloc(size: usize) ?[*]u8 {
    const raw = M().alloc(size + header) orelse return null;
    @as(*usize, @ptrCast(raw)).* = size;
    return raw + header;
}

pub fn free(p: ?*anyopaque) void {
    const q: [*]u8 = @ptrCast(p orelse return);
    M().free(@alignCast(q - header));
}

fn vcall(p: *anyopaque, slot: usize) u32 {
    const vtbl: [*]const usize = @as(*const [*]const usize, @ptrCast(@alignCast(p))).*;
    const f: *const fn (*anyopaque) callconv(cc) u32 = @ptrFromInt(vtbl[slot]);
    return f(p);
}

// BSTR: the length in bytes in the 4 before it, a 0 after; in a
// block with 16 bytes before the text (KERNEL's header)

fn bstrBlock(bytes: u32) BSTR {
    const raw = M().alloc(header + bytes + 2) orelse return null;
    @as(*align(1) u32, @ptrCast(raw + header - 4)).* = bytes;
    const p: [*]u16 = @ptrCast(@alignCast(raw + header));
    p[bytes / 2] = 0;
    @as([*]u8, @ptrCast(p))[bytes] = 0;
    return p;
}

fn bstrFree(b: BSTR) void {
    const p: [*]u8 = @ptrCast(b orelse return);
    M().free(@alignCast(p - header));
}

fn bstrBytes(b: BSTR) u32 {
    const p: [*]const u8 = @ptrCast(b orelse return 0);
    return @as(*align(1) const u32, @ptrCast(p - 4)).*;
}

pub fn SysAllocString(s: ?[*:0]const u16) callconv(cc) BSTR {
    const p = s orelse return null;
    return SysAllocStringLen(p, @intCast(zdos.win32.wideLen(p)));
}

pub fn SysAllocStringLen(s: ?[*]const u16, n: u32) callconv(cc) BSTR {
    const b = bstrBlock(n * 2) orelse return null;
    if (s) |src| @memcpy(b[0..n], src[0..n]) else @memset(b[0..n], 0);
    return b;
}

pub fn SysAllocStringByteLen(s: ?[*]const u8, n: u32) callconv(cc) BSTR {
    const b = bstrBlock(n) orelse return null;
    const bytes: [*]u8 = @ptrCast(b);
    if (s) |src| @memcpy(bytes[0..n], src[0..n]) else @memset(bytes[0..n], 0);
    return b;
}

pub fn SysReAllocString(b: *BSTR, s: ?[*:0]const u16) callconv(cc) i32 {
    const n = SysAllocString(s) orelse return 0;
    bstrFree(b.*);
    b.* = n;
    return 1;
}

pub fn SysReAllocStringLen(b: *BSTR, s: ?[*]const u16, len: u32) callconv(cc) i32 {
    const n = SysAllocStringLen(s, len) orelse return 0;
    bstrFree(b.*);
    b.* = n;
    return 1;
}

pub fn SysFreeString(b: BSTR) callconv(cc) void {
    bstrFree(b);
}

pub fn SysStringLen(b: BSTR) callconv(cc) u32 {
    return bstrBytes(b) / 2;
}

pub fn SysStringByteLen(b: BSTR) callconv(cc) u32 {
    return bstrBytes(b);
}

// VARIANTS: what they hold released or copied by its type

pub fn VariantInit(v: *VARIANT) callconv(cc) void {
    v.vt = o.VT_EMPTY;
    v.wReserved1 = 0;
    v.wReserved2 = 0;
    v.wReserved3 = 0;
}

fn clearValue(v: *VARIANT, prop: bool) HRESULT {
    const vt = v.vt;
    if (vt & o.VT_BYREF == 0) switch (vt) {
        o.VT_BSTR => bstrFree(@ptrFromInt(v.value.ptr)),
        o.VT_UNKNOWN, o.VT_DISPATCH => if (v.value.ptr != 0) {
            _ = vcall(@ptrFromInt(v.value.ptr), 2);
        },
        o.VT_LPSTR, o.VT_LPWSTR, o.VT_CLSID => if (prop) free(@ptrFromInt(v.value.ptr)),
        o.VT_BLOB => if (prop) free(@ptrFromInt(v.value.two[1])),
        else => if (vt & o.VT_ARRAY != 0) {
            const r = safearray.SafeArrayDestroy(@ptrFromInt(v.value.ptr));
            if (r != S_OK) return r;
        } else if (vt & o.VT_VECTOR != 0) return DISP_E_BADVARTYPE,
    };
    VariantInit(v);
    return S_OK;
}

pub fn VariantClear(v: *VARIANT) callconv(cc) HRESULT {
    return clearValue(v, false);
}

fn copyValue(dst: *VARIANT, src: *const VARIANT, prop: bool) HRESULT {
    if (dst == src) return S_OK;
    const r = clearValue(dst, prop);
    if (r != S_OK) return r;
    dst.* = src.*;
    if (src.vt & o.VT_BYREF != 0) return S_OK;
    switch (src.vt) {
        o.VT_BSTR => if (src.value.ptr != 0) {
            const b: BSTR = @ptrFromInt(src.value.ptr);
            const n = SysAllocStringByteLen(@ptrCast(b), bstrBytes(b)) orelse {
                VariantInit(dst);
                return E_OUTOFMEMORY;
            };
            dst.value.ptr = @intFromPtr(n);
        },
        o.VT_UNKNOWN, o.VT_DISPATCH => if (src.value.ptr != 0) {
            _ = vcall(@ptrFromInt(src.value.ptr), 1);
        },
        o.VT_LPWSTR => if (prop and src.value.ptr != 0) {
            const s: [*:0]const u16 = @ptrFromInt(src.value.ptr);
            const n = zdos.win32.wideLen(s) + 1;
            const p: [*]u16 = @ptrCast(@alignCast(alloc(n * 2) orelse return E_OUTOFMEMORY));
            @memcpy(p[0..n], s[0..n]);
            dst.value.ptr = @intFromPtr(p);
        },
        o.VT_LPSTR => if (prop and src.value.ptr != 0) {
            const s: [*:0]const u8 = @ptrFromInt(src.value.ptr);
            const n = std.mem.len(s) + 1;
            const p = alloc(n) orelse return E_OUTOFMEMORY;
            @memcpy(p[0..n], s[0..n]);
            dst.value.ptr = @intFromPtr(p);
        },
        else => if (src.vt & o.VT_ARRAY != 0 and src.value.ptr != 0) {
            var copy: ?*o.SAFEARRAY = null;
            const rc = safearray.SafeArrayCopy(@ptrFromInt(src.value.ptr), &copy);
            if (rc != S_OK) {
                VariantInit(dst);
                return rc;
            }
            dst.value.ptr = @intFromPtr(copy);
        },
    }
    return S_OK;
}

pub fn VariantCopy(dst: *VARIANT, src: *const VARIANT) callconv(cc) HRESULT {
    return copyValue(dst, src, false);
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
