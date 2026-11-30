// What OLE.ZDL's parts share: interface IDs, GUIDs compared, memory
// blocks in KERNEL's layout (an HGLOBAL is its block's address),
// the libraries it calls (USER, ADVAPI) and IUnknown's calls.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const o = zdos.ole_api;
pub const GUID = o.GUID;
pub const HRESULT = o.HRESULT;
pub const cc = zdos.win32.cc;

pub const S_OK = zdos.win32.S_OK;
pub const S_FALSE = zdos.win32.S_FALSE;
pub fn hr(x: u32) HRESULT {
    return @bitCast(x);
}
pub const E_NOTIMPL = zdos.win32.E_NOTIMPL;
pub const E_NOINTERFACE = zdos.win32.E_NOINTERFACE;
pub const E_POINTER = zdos.win32.E_POINTER;
pub const E_FAIL = zdos.win32.E_FAIL;
pub const E_UNEXPECTED = zdos.win32.E_UNEXPECTED;
pub const E_OUTOFMEMORY = zdos.win32.E_OUTOFMEMORY;
pub const E_INVALIDARG = zdos.win32.E_INVALIDARG;
pub const E_ACCESSDENIED = hr(0x80070005);

// "{XXXXXXXX-0000-0000-C000-000000000046}": OLE's own interfaces
pub fn ole(d1: u32) GUID {
    return .{ .Data1 = d1, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
}
pub const guid = zdos.win32.guid;

pub const IID_IUnknown = ole(0x00000000);
pub const IID_IClassFactory = ole(0x00000001);
pub const IID_IMarshal = ole(0x00000003);
pub const IID_ILockBytes = ole(0x0000000A);
pub const IID_IStorage = ole(0x0000000B);
pub const IID_IStream = ole(0x0000000C);
pub const IID_IEnumSTATSTG = ole(0x0000000D);
pub const IID_IBindCtx = ole(0x0000000E);
pub const IID_IMoniker = ole(0x0000000F);
pub const IID_IRunningObjectTable = ole(0x00000010);
pub const IID_IEnumMoniker = ole(0x00000102);
pub const IID_IEnumUnknown = ole(0x00000100);
pub const IID_IEnumString = ole(0x00000101);
pub const IID_IPersist = ole(0x0000010C);
pub const IID_IPersistStream = ole(0x00000109);
pub const IID_IPersistStorage = ole(0x0000010A);
pub const IID_IPersistFile = ole(0x0000010B);
pub const IID_IViewObject = ole(0x0000010D);
pub const IID_IDataObject = ole(0x0000010E);
pub const IID_IDataAdviseHolder = ole(0x00000110);
pub const IID_IOleAdviseHolder = ole(0x00000111);
pub const IID_IOleObject = ole(0x00000112);
pub const IID_IRunnableObject = ole(0x00000126);
pub const IID_IExternalConnection = ole(0x00000019);
pub const IID_IEnumSTATDATA = ole(0x00000105);
pub const IID_ISequentialStream = guid(0x0c733a30, 0x2a1c, 0x11ce, .{ 0xad, 0xe5, 0x00, 0xaa, 0x00, 0x44, 0x77, 0x3d });
pub const IID_IErrorInfo = guid(0x1CF2B120, 0x547D, 0x101B, .{ 0x8E, 0x65, 0x08, 0x00, 0x2B, 0x2B, 0xD1, 0x19 });
pub const IID_ICreateErrorInfo = guid(0x22F03340, 0x547D, 0x101B, .{ 0x8E, 0x65, 0x08, 0x00, 0x2B, 0x2B, 0xD1, 0x19 });
pub const IID_IAgileObject = guid(0x94ea2b94, 0xe9cc, 0x49e0, .{ 0xc0, 0xff, 0xee, 0x64, 0xca, 0x8f, 0x5b, 0x90 });

pub fn eq(a: *const GUID, b: GUID) bool {
    return std.meta.eql(a.*, b);
}

// MEMORY: KERNEL's blocks (16 bytes before, the size first), so an
// HGLOBAL made here or by GlobalAlloc is the same thing
pub const header = 16;

fn M() *const abi.MemoryApi {
    return zdos.table().memory;
}

pub fn alloc(size: usize) ?[*]u8 {
    const raw = M().alloc(size + header) orelse return null;
    @as(*usize, @ptrCast(raw)).* = size;
    const p = raw + header;
    @memset(p[0..size], 0);
    return p;
}

pub fn free(p: ?*anyopaque) void {
    const q: [*]u8 = @ptrCast(p orelse return);
    M().free(@alignCast(q - header));
}

pub fn sizeOf(p: *const anyopaque) usize {
    const q: [*]const u8 = @ptrCast(p);
    return @as(*const usize, @ptrCast(@alignCast(q - header))).*;
}

// A new block of size with the old one's bytes (the old one freed)
pub fn resize(p: ?*anyopaque, size: usize) ?[*]u8 {
    const n = alloc(size) orelse return null;
    if (p) |old| {
        const k = @min(sizeOf(old), size);
        @memcpy(n[0..k], @as([*]const u8, @ptrCast(old))[0..k]);
        free(old);
    }
    return n;
}

// A UTF-16 string as CoTaskMemAlloc gives (OLE's CoTaskMemAlloc is
// this block too)
pub fn dupWide(s: []const u16) ?[*:0]u16 {
    const p: [*]u16 = @ptrCast(@alignCast(alloc((s.len + 1) * 2) orelse return null));
    @memcpy(p[0..s.len], s);
    p[s.len] = 0;
    return @ptrCast(p);
}

pub fn wideLen(s: [*:0]const u16) usize {
    return zdos.win32.wideLen(s);
}

// IUNKNOWN'S CALLS ON ANOTHER OBJECT: by vtable slot
pub fn vtbl(p: *anyopaque) [*]const usize {
    return @as(*const [*]const usize, @ptrCast(@alignCast(p))).*;
}

pub fn addRef(p: *anyopaque) u32 {
    const f: *const fn (*anyopaque) callconv(cc) u32 = @ptrFromInt(vtbl(p)[1]);
    return f(p);
}

pub fn release(p: *anyopaque) u32 {
    const f: *const fn (*anyopaque) callconv(cc) u32 = @ptrFromInt(vtbl(p)[2]);
    return f(p);
}

pub fn query(p: *anyopaque, id: GUID, out: *?*anyopaque) HRESULT {
    const f: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT = @ptrFromInt(vtbl(p)[0]);
    return f(p, &id, out);
}

// The method at slot n, typed by the caller
pub fn method(comptime F: type, p: *anyopaque, n: usize) F {
    return @ptrFromInt(vtbl(p)[n]);
}

// THE LIBRARIES OLE CALLS
var user_t: ?*const zdos.user_api.Api = null;
var advapi_t: ?*const zdos.advapi_api.Api = null;
var kernel_t: ?*const zdos.kernel_api.Api = null;

pub fn U() ?*const zdos.user_api.Api {
    if (user_t == null) user_t = zdos.library(zdos.user_api.Api, "USER") catch return null;
    return user_t;
}

pub fn A() ?*const zdos.advapi_api.Api {
    if (advapi_t == null) advapi_t = zdos.library(zdos.advapi_api.Api, "ADVAPI") catch return null;
    return advapi_t;
}

pub fn K() ?*const zdos.kernel_api.Api {
    if (kernel_t == null) kernel_t = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return null;
    return kernel_t;
}

// The registry's HKEY_CLASSES_ROOT: a REG_SZ under path (UTF-8),
// value name (null: the default) into out; its length
pub fn classesText(path: []const u8, value: ?[*:0]const u16, out: []u16) ?usize {
    const a = A() orelse return null;
    var wp: [300]u16 = undefined;
    const n = zdos.win32.toWide(path, wp[0 .. wp.len - 1]);
    wp[n] = 0;
    var size: u32 = @intCast(out.len * 2);
    const RRF_RT_REG_SZ = 0x2;
    if (a.RegGetValueW(zdos.advapi_api.HKEY_CLASSES_ROOT, @ptrCast(&wp), value, RRF_RT_REG_SZ, null, out.ptr, &size) != 0) return null;
    return std.mem.indexOfScalar(u16, out[0 .. size / 2], 0) orelse size / 2;
}

// "{XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX}" (38 bytes)
pub fn guidText(g: *const GUID, out: *[38]u8) []const u8 {
    _ = std.fmt.bufPrint(out, "{{{X:0>8}-{X:0>4}-{X:0>4}-{X:0>2}{X:0>2}-{X:0>2}{X:0>2}{X:0>2}{X:0>2}{X:0>2}{X:0>2}}}", .{
        g.Data1, g.Data2, g.Data3, g.Data4[0], g.Data4[1], g.Data4[2], g.Data4[3], g.Data4[4], g.Data4[5], g.Data4[6], g.Data4[7],
    }) catch {};
    return out;
}

pub fn parseGuid(s: []const u16) ?GUID {
    if (s.len != 38 or s[0] != '{' or s[37] != '}') return null;
    var b: [38]u8 = undefined;
    for (s, 0..) |c, i| {
        if (c > 127) return null;
        b[i] = @intCast(c);
    }
    const h = struct {
        fn x(t: []const u8) ?u64 {
            return std.fmt.parseInt(u64, t, 16) catch null;
        }
    };
    if (b[9] != '-' or b[14] != '-' or b[19] != '-' or b[24] != '-') return null;
    var g: GUID = undefined;
    g.Data1 = @intCast(h.x(b[1..9]) orelse return null);
    g.Data2 = @intCast(h.x(b[10..14]) orelse return null);
    g.Data3 = @intCast(h.x(b[15..19]) orelse return null);
    g.Data4[0] = @intCast(h.x(b[20..22]) orelse return null);
    g.Data4[1] = @intCast(h.x(b[22..24]) orelse return null);
    for (0..6) |i| g.Data4[2 + i] = @intCast(h.x(b[25 + i * 2 .. 27 + i * 2]) orelse return null);
    return g;
}

// A simple COM object's reference count helpers
pub fn incr(r: *u32) u32 {
    return @atomicRmw(u32, r, .Add, 1, .monotonic) + 1;
}

pub fn decr(r: *u32) u32 {
    return @atomicRmw(u32, r, .Sub, 1, .acq_rel) - 1;
}

// A lock for the tables (held briefly; never across a program's
// calls that could come back to the same table)
pub const Lock = struct {
    held: bool = false,

    pub fn lock(l: *Lock) void {
        while (@cmpxchgWeak(bool, &l.held, false, true, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
    }

    pub fn unlock(l: *Lock) void {
        @atomicStore(bool, &l.held, false, .release);
    }
};
