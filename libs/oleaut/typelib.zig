// TYPE LIBRARIES: the MSFT format (MIDL's .tlb, alone or as a
// program's TYPELIB resource), read for what registering and
// finding types needs: the library's identity, every type's name,
// GUID, kind, flags, version, counts and help text.
// Members (functions, variables, their names) and Invoke aren't
// read (E_NOTIMPL), nor the older SLTG format (TYPE_E_UNSUPFORMAT).
const std = @import("std");
const zdos = @import("zdos");
const ole = @import("../oleaut.zig");
const o = zdos.ole_api;
const cc = zdos.win32.cc;
const HRESULT = o.HRESULT;
const GUID = o.GUID;
const BSTR = o.BSTR;
const a = zdos.allocator;

fn hr(x: u32) HRESULT {
    return @bitCast(x);
}
const S_OK = zdos.win32.S_OK;
const S_FALSE = zdos.win32.S_FALSE;
const E_INVALIDARG = zdos.win32.E_INVALIDARG;
const E_OUTOFMEMORY = zdos.win32.E_OUTOFMEMORY;
const E_NOTIMPL = zdos.win32.E_NOTIMPL;
const E_NOINTERFACE = zdos.win32.E_NOINTERFACE;
const E_FAIL = zdos.win32.E_FAIL;
const TYPE_E_CANTLOADLIBRARY = hr(0x80029C4A);
const TYPE_E_UNSUPFORMAT = hr(0x80028019);
const TYPE_E_ELEMENTNOTFOUND = hr(0x8002802B);
const TYPE_E_LIBNOTREGISTERED = hr(0x8002801D);
const TYPE_E_REGISTRYACCESS = hr(0x8002801C);

fn ole2(d1: u32) GUID {
    return .{ .Data1 = d1, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
}
const IID_IUnknown = ole2(0);
const IID_ITypeLib = ole2(0x00020402);
const IID_ITypeInfo = ole2(0x00020401);
const PSOAInterface = ole2(0x00020424);

const same = zdos.win32.sameGuid;

// THE FILE: header, the types' offsets, then 15 segments (offset,
// length, two reserved); types (0x64 bytes each) in segment 0, GUIDs
// (24 bytes) in 5, names (hash, next, length byte, text) in 7,
// strings (a 16-bit length, text) in 8

const Seg = struct { off: u32, len: u32 };

const Lib = struct {
    vtbl: *const LibVtbl = &lib_vtbl,
    refs: u32 = 1,
    data: []u8,
    segs: [15]Seg = undefined,
    types: u32 = 0,
    path: []u16 = &.{},

    fn of(p: *anyopaque) *Lib {
        return @ptrCast(@alignCast(p));
    }

    fn u32At(l: *const Lib, at: usize) u32 {
        if (at + 4 > l.data.len) return 0xFFFFFFFF;
        return std.mem.readInt(u32, l.data[at..][0..4], .little);
    }

    fn guidAt(l: *const Lib, off: u32) GUID {
        var g = std.mem.zeroes(GUID);
        const s = l.segs[5];
        if (off == 0xFFFFFFFF or off + 16 > s.len) return g;
        @memcpy(std.mem.asBytes(&g), l.data[s.off + off ..][0..16]);
        return g;
    }

    // A name's ANSI text
    fn nameAt(l: *const Lib, off: u32) []const u8 {
        const s = l.segs[7];
        if (off == 0xFFFFFFFF or off + 12 > s.len) return "";
        const at = s.off + off;
        const n = l.data[at + 8];
        if (at + 12 + n > l.data.len) return "";
        return l.data[at + 12 ..][0..n];
    }

    fn stringAt(l: *const Lib, off: u32) ?[]const u8 {
        const s = l.segs[8];
        if (off == 0xFFFFFFFF or off + 2 > s.len) return null;
        const at = s.off + off;
        const n = std.mem.readInt(u16, l.data[at..][0..2], .little);
        if (at + 2 + n > l.data.len) return null;
        return l.data[at + 2 ..][0..n];
    }

    fn typeAt(l: *const Lib, i: u32, field: usize) u32 {
        return l.u32At(l.segs[0].off + i * 0x64 + field * 4);
    }
};

fn parse(l: *Lib) HRESULT {
    const d = l.data;
    if (d.len < 0x54 + 15 * 16) return TYPE_E_UNSUPFORMAT;
    if (!std.mem.eql(u8, d[0..4], "MSFT")) return if (std.mem.eql(u8, d[0..4], "SLTG")) TYPE_E_UNSUPFORMAT else TYPE_E_CANTLOADLIBRARY;
    l.types = l.u32At(32);
    if (l.types > 65535) return TYPE_E_UNSUPFORMAT;
    var at: usize = 0x54;
    if (l.u32At(20) & 0x100 != 0) at += 4; // a help string DLL
    at += 4 * @as(usize, l.types);
    for (&l.segs, 0..) |*s, i| {
        s.* = .{ .off = l.u32At(at + i * 16), .len = l.u32At(at + i * 16 + 4) };
        if (s.off == 0xFFFFFFFF) s.* = .{ .off = 0, .len = 0 };
        if (@as(u64, s.off) + s.len > d.len) return TYPE_E_UNSUPFORMAT;
    }
    if (@as(u64, l.types) * 0x64 > l.segs[0].len) return TYPE_E_UNSUPFORMAT;
    return S_OK;
}

// THE BYTES: a file, else a TYPELIB resource of a module (number 1,
// or the one after "\" in "name.dll\2")
fn readFile(path: [*:0]const u16) ?[]u8 {
    const k = K() orelse return null;
    const h = k.CreateFileW(path, 0x80000000, 1, null, 3, 0x80, 0);
    if (h == zdos.kernel_api.INVALID_HANDLE_VALUE) return null;
    defer _ = k.CloseHandle(h);
    var size: i64 = 0;
    if (k.GetFileSizeEx(h, &size) == 0 or size <= 0 or size > 64 << 20) return null;
    const buf = a.alloc(u8, @intCast(size)) catch return null;
    var got: u32 = 0;
    if (k.ReadFile(h, buf.ptr, @intCast(size), &got, null) == 0 or got != size) {
        a.free(buf);
        return null;
    }
    return buf;
}

fn readResource(path: [*:0]const u16, id: u16) ?[]u8 {
    const k = K() orelse return null;
    const m = k.LoadLibraryExW(path, 0, 2); // LOAD_LIBRARY_AS_DATAFILE
    if (m == 0) return null;
    const kind = std.unicode.utf8ToUtf16LeStringLiteral("TYPELIB");
    const r = k.FindResourceW(m, @ptrFromInt(id), kind);
    if (r == 0) return null;
    const g = k.LoadResource(m, r);
    const p: [*]const u8 = @ptrCast(k.LockResource(g) orelse return null);
    const n = k.SizeofResource(m, r);
    return a.dupe(u8, p[0..n]) catch null;
}

var kernel_t: ?*const zdos.kernel_api.Api = null;
var advapi_t: ?*const zdos.advapi_api.Api = null;

fn K() ?*const zdos.kernel_api.Api {
    if (kernel_t == null) kernel_t = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return null;
    return kernel_t;
}

fn A() ?*const zdos.advapi_api.Api {
    if (advapi_t == null) advapi_t = zdos.library(zdos.advapi_api.Api, "ADVAPI") catch return null;
    return advapi_t;
}

fn load(path: [*:0]const u16, out: *?*anyopaque) HRESULT {
    var name: [520:0]u16 = undefined;
    const span = std.mem.span(path);
    if (span.len == 0 or span.len >= name.len) return TYPE_E_CANTLOADLIBRARY;
    @memcpy(name[0..span.len], span);
    name[span.len] = 0;
    var id: u16 = 1;
    var data = readFile(&name);
    if (data == null) {
        // "module\n": the n-th TYPELIB resource:
        if (std.mem.lastIndexOfScalar(u16, span, '\\')) |cut| {
            var n: u32 = 0;
            var ok = cut + 1 < span.len;
            for (span[cut + 1 ..]) |c| {
                if (c < '0' or c > '9') ok = false else n = n * 10 + (c - '0');
            }
            if (ok and n > 0 and n < 65536) {
                name[cut] = 0;
                id = @intCast(n);
            }
        }
    }
    if (data) |dd| if (dd.len >= 2 and dd[0] == 'M' and dd[1] == 'Z') {
        a.free(dd);
        data = null;
    };
    if (data == null) data = readResource(&name, id);
    const d = data orelse return TYPE_E_CANTLOADLIBRARY;
    const l = a.create(Lib) catch {
        a.free(d);
        return E_OUTOFMEMORY;
    };
    l.* = .{ .data = d };
    const r = parse(l);
    if (r != S_OK) {
        a.free(d);
        a.destroy(l);
        return r;
    }
    // the full path (registering writes it):
    var full: [520]u16 = undefined;
    var n: usize = span.len;
    if (K()) |k| {
        const m = k.GetFullPathNameW(&name, 520, &full, null);
        if (m > 0 and m < 520) n = m else @memcpy(full[0..span.len], span);
    } else @memcpy(full[0..span.len], span);
    l.path = a.dupe(u16, full[0..n]) catch &.{};
    out.* = l;
    return S_OK;
}

// ITypeLib

const LibVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    GetTypeInfoCount: *const fn (*anyopaque) callconv(cc) u32,
    GetTypeInfo: *const fn (*anyopaque, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    GetTypeInfoType: *const fn (*anyopaque, u32, ?*u32) callconv(cc) HRESULT,
    GetTypeInfoOfGuid: *const fn (*anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    GetLibAttr: *const fn (*anyopaque, ?*?*TLIBATTR) callconv(cc) HRESULT,
    GetTypeComp: *const fn (*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    GetDocumentation: *const fn (*anyopaque, i32, ?*BSTR, ?*BSTR, ?*u32, ?*BSTR) callconv(cc) HRESULT,
    IsName: *const fn (*anyopaque, ?[*:0]u16, u32, ?*i32) callconv(cc) HRESULT,
    FindName: *const fn (*anyopaque, ?[*:0]u16, u32, ?[*]?*anyopaque, ?[*]i32, ?*u16) callconv(cc) HRESULT,
    ReleaseTLibAttr: *const fn (*anyopaque, ?*TLIBATTR) callconv(cc) void,
};

// TLIBATTR: the library's GUID, locale, system, version, flags
const TLIBATTR = extern struct { guid: GUID, lcid: u32, syskind: u32, wMajorVerNum: u16, wMinorVerNum: u16, wLibFlags: u16 };

const lib_vtbl: LibVtbl = .{
    .QueryInterface = libQuery,
    .AddRef = libAddRef,
    .Release = libRelease,
    .GetTypeInfoCount = libCount,
    .GetTypeInfo = libTypeInfo,
    .GetTypeInfoType = libTypeKind,
    .GetTypeInfoOfGuid = libOfGuid,
    .GetLibAttr = libAttr,
    .GetTypeComp = libComp,
    .GetDocumentation = libDoc,
    .IsName = libIsName,
    .FindName = libFindName,
    .ReleaseTLibAttr = libReleaseAttr,
};

fn libQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (same(id, IID_IUnknown) or same(id, IID_ITypeLib)) {
        _ = libAddRef(p);
        out.* = p;
        return S_OK;
    }
    out.* = null;
    return E_NOINTERFACE;
}

fn libAddRef(p: *anyopaque) callconv(cc) u32 {
    return @atomicRmw(u32, &Lib.of(p).refs, .Add, 1, .monotonic) + 1;
}

fn libRelease(p: *anyopaque) callconv(cc) u32 {
    const l = Lib.of(p);
    const n = @atomicRmw(u32, &l.refs, .Sub, 1, .acq_rel) - 1;
    if (n == 0) {
        a.free(l.data);
        if (l.path.len > 0) a.free(l.path);
        a.destroy(l);
    }
    return n;
}

fn libCount(p: *anyopaque) callconv(cc) u32 {
    return Lib.of(p).types;
}

fn libTypeInfo(p: *anyopaque, i: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    r.* = null;
    const l = Lib.of(p);
    if (i >= l.types) return TYPE_E_ELEMENTNOTFOUND;
    const t = a.create(Info) catch return E_OUTOFMEMORY;
    _ = libAddRef(p);
    t.* = .{ .lib = l, .index = i };
    r.* = t;
    return S_OK;
}

fn kindOf(l: *const Lib, i: u32) u32 {
    return l.typeAt(i, 0) & 0xF;
}

fn libTypeKind(p: *anyopaque, i: u32, out: ?*u32) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    const l = Lib.of(p);
    if (i >= l.types) return TYPE_E_ELEMENTNOTFOUND;
    r.* = kindOf(l, i);
    return S_OK;
}

fn libOfGuid(p: *anyopaque, g: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const want = g orelse return E_INVALIDARG;
    const l = Lib.of(p);
    var i: u32 = 0;
    while (i < l.types) : (i += 1) {
        if (same(want, l.guidAt(l.typeAt(i, 11)))) return libTypeInfo(p, i, out);
    }
    if (out) |r| r.* = null;
    return TYPE_E_ELEMENTNOTFOUND;
}

fn libAttr(p: *anyopaque, out: ?*?*TLIBATTR) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    const l = Lib.of(p);
    const t = a.create(TLIBATTR) catch return E_OUTOFMEMORY;
    const ver = l.u32At(24);
    t.* = .{ .guid = l.guidAt(l.u32At(8)), .lcid = l.u32At(12), .syskind = l.u32At(20) & 0xF, .wMajorVerNum = @truncate(ver), .wMinorVerNum = @truncate(ver >> 16), .wLibFlags = @truncate(l.u32At(28)) };
    r.* = t;
    return S_OK;
}

fn libReleaseAttr(_: *anyopaque, t: ?*TLIBATTR) callconv(cc) void {
    if (t) |x| a.destroy(x);
}

fn libComp(_: *anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |r| r.* = null;
    return E_NOTIMPL;
}

fn bstrOf(s: ?[]const u8) BSTR {
    const t = s orelse return null;
    var w: [512]u16 = undefined;
    const n = zdos.win32.toWide(t, &w);
    return ole.SysAllocStringLen(&w, @intCast(n));
}

// The library's (index -1) or a type's name, help string, context
fn docOf(l: *const Lib, index: i32, name: ?*BSTR, doc: ?*BSTR, ctx: ?*u32, file: ?*BSTR) HRESULT {
    if (index == -1) {
        if (name) |x| x.* = bstrOf(l.nameAt(l.u32At(56)));
        if (doc) |x| x.* = bstrOf(l.stringAt(l.u32At(36)));
        if (ctx) |x| x.* = l.u32At(44);
        if (file) |x| x.* = bstrOf(l.stringAt(l.u32At(60)));
        return S_OK;
    }
    if (index < 0 or index >= l.types) return TYPE_E_ELEMENTNOTFOUND;
    const i: u32 = @intCast(index);
    if (name) |x| x.* = bstrOf(l.nameAt(l.typeAt(i, 13)));
    if (doc) |x| x.* = bstrOf(l.stringAt(l.typeAt(i, 15)));
    if (ctx) |x| x.* = l.typeAt(i, 17);
    if (file) |x| x.* = bstrOf(l.stringAt(l.u32At(60)));
    return S_OK;
}

fn libDoc(p: *anyopaque, index: i32, name: ?*BSTR, doc: ?*BSTR, ctx: ?*u32, file: ?*BSTR) callconv(cc) HRESULT {
    return docOf(Lib.of(p), index, name, doc, ctx, file);
}

fn sameName(w: []const u16, n: []const u8) bool {
    if (w.len != n.len) return false;
    for (w, n) |c, d| if (zdos.win32.upper(c) != zdos.win32.upper(d)) return false;
    return true;
}

// The types' names only (members aren't read)
fn libIsName(p: *anyopaque, name: ?[*:0]u16, _: u32, out: ?*i32) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    const l = Lib.of(p);
    const w = std.mem.span(name orelse return E_INVALIDARG);
    r.* = 0;
    var i: u32 = 0;
    while (i < l.types) : (i += 1) if (sameName(w, l.nameAt(l.typeAt(i, 13)))) {
        r.* = 1;
    };
    return S_OK;
}

fn libFindName(p: *anyopaque, name: ?[*:0]u16, _: u32, infos: ?[*]?*anyopaque, ids: ?[*]i32, found: ?*u16) callconv(cc) HRESULT {
    const l = Lib.of(p);
    const w = std.mem.span(name orelse return E_INVALIDARG);
    const f = found orelse return E_INVALIDARG;
    const ti = infos orelse return E_INVALIDARG;
    const mid = ids orelse return E_INVALIDARG;
    const max = f.*;
    var n: u16 = 0;
    var i: u32 = 0;
    while (i < l.types and n < max) : (i += 1) if (sameName(w, l.nameAt(l.typeAt(i, 13)))) {
        if (libTypeInfo(p, i, &ti[n]) != S_OK) break;
        mid[n] = -1;
        n += 1;
    };
    f.* = n;
    return S_OK;
}

// ITypeInfo: a type's identity; its members not read

const InfoVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    GetTypeAttr: *const fn (*anyopaque, ?*?*TYPEATTR) callconv(cc) HRESULT,
    GetTypeComp: *const fn (*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    GetFuncDesc: *const fn (*anyopaque, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    GetVarDesc: *const fn (*anyopaque, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    GetNames: *const fn (*anyopaque, i32, ?[*]BSTR, u32, ?*u32) callconv(cc) HRESULT,
    GetRefTypeOfImplType: *const fn (*anyopaque, u32, ?*u32) callconv(cc) HRESULT,
    GetImplTypeFlags: *const fn (*anyopaque, u32, ?*i32) callconv(cc) HRESULT,
    GetIDsOfNames: *const fn (*anyopaque, ?[*]const ?[*:0]const u16, u32, ?[*]i32) callconv(cc) HRESULT,
    Invoke: *const fn (*anyopaque, ?*anyopaque, i32, u16, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*u32) callconv(cc) HRESULT,
    GetDocumentation: *const fn (*anyopaque, i32, ?*BSTR, ?*BSTR, ?*u32, ?*BSTR) callconv(cc) HRESULT,
    GetDllEntry: *const fn (*anyopaque, i32, u32, ?*BSTR, ?*BSTR, ?*u16) callconv(cc) HRESULT,
    GetRefTypeInfo: *const fn (*anyopaque, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    AddressOfMember: *const fn (*anyopaque, i32, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    CreateInstance: *const fn (*anyopaque, ?*anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    GetMops: *const fn (*anyopaque, i32, ?*BSTR) callconv(cc) HRESULT,
    GetContainingTypeLib: *const fn (*anyopaque, ?*?*anyopaque, ?*u32) callconv(cc) HRESULT,
    ReleaseTypeAttr: *const fn (*anyopaque, ?*TYPEATTR) callconv(cc) void,
    ReleaseFuncDesc: *const fn (*anyopaque, ?*anyopaque) callconv(cc) void,
    ReleaseVarDesc: *const fn (*anyopaque, ?*anyopaque) callconv(cc) void,
};

// TYPEATTR (Windows' layout)
const TYPEATTR = extern struct {
    guid: GUID,
    lcid: u32,
    dwReserved: u32 = 0,
    memidConstructor: i32 = -1,
    memidDestructor: i32 = -1,
    lpstrSchema: ?[*:0]u16 = null,
    cbSizeInstance: u32,
    typekind: u32,
    cFuncs: u16,
    cVars: u16,
    cImplTypes: u16,
    cbSizeVft: u16,
    cbAlignment: u16,
    wTypeFlags: u16,
    wMajorVerNum: u16,
    wMinorVerNum: u16,
    tdescAlias: extern struct { p: usize = 0, vt: u16 = 0 } = .{},
    idldescType: extern struct { reserved: usize = 0, flags: u16 = 0 } = .{},
};

const Info = struct {
    vtbl: *const InfoVtbl = &info_vtbl,
    refs: u32 = 1,
    lib: *Lib,
    index: u32,

    fn of(p: *anyopaque) *Info {
        return @ptrCast(@alignCast(p));
    }
};

comptime {
    std.debug.assert(@offsetOf(Lib, "vtbl") == 0 and @offsetOf(Info, "vtbl") == 0);
}

fn notImpl(comptime T: type) T {
    const F = @typeInfo(@typeInfo(T).pointer.child).@"fn";
    return switch (F.params.len) {
        2 => struct {
            fn f(_: *anyopaque, _: F.params[1].type.?) callconv(cc) HRESULT {
                return E_NOTIMPL;
            }
        }.f,
        3 => struct {
            fn f(_: *anyopaque, _: F.params[1].type.?, _: F.params[2].type.?) callconv(cc) HRESULT {
                return E_NOTIMPL;
            }
        }.f,
        4 => struct {
            fn f(_: *anyopaque, _: F.params[1].type.?, _: F.params[2].type.?, _: F.params[3].type.?) callconv(cc) HRESULT {
                return E_NOTIMPL;
            }
        }.f,
        5 => struct {
            fn f(_: *anyopaque, _: F.params[1].type.?, _: F.params[2].type.?, _: F.params[3].type.?, _: F.params[4].type.?) callconv(cc) HRESULT {
                return E_NOTIMPL;
            }
        }.f,
        6 => struct {
            fn f(_: *anyopaque, _: F.params[1].type.?, _: F.params[2].type.?, _: F.params[3].type.?, _: F.params[4].type.?, _: F.params[5].type.?) callconv(cc) HRESULT {
                return E_NOTIMPL;
            }
        }.f,
        8 => struct {
            fn f(_: *anyopaque, _: F.params[1].type.?, _: F.params[2].type.?, _: F.params[3].type.?, _: F.params[4].type.?, _: F.params[5].type.?, _: F.params[6].type.?, _: F.params[7].type.?) callconv(cc) HRESULT {
                return E_NOTIMPL;
            }
        }.f,
        else => @compileError("arguments"),
    };
}

fn noRelease(_: *anyopaque, _: ?*anyopaque) callconv(cc) void {}

const info_vtbl: InfoVtbl = .{
    .QueryInterface = infoQuery,
    .AddRef = infoAddRef,
    .Release = infoRelease,
    .GetTypeAttr = infoAttr,
    .GetTypeComp = notImpl(*const fn (*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT),
    .GetFuncDesc = notImpl(*const fn (*anyopaque, u32, ?*?*anyopaque) callconv(cc) HRESULT),
    .GetVarDesc = notImpl(*const fn (*anyopaque, u32, ?*?*anyopaque) callconv(cc) HRESULT),
    .GetNames = notImpl(*const fn (*anyopaque, i32, ?[*]BSTR, u32, ?*u32) callconv(cc) HRESULT),
    .GetRefTypeOfImplType = notImpl(*const fn (*anyopaque, u32, ?*u32) callconv(cc) HRESULT),
    .GetImplTypeFlags = notImpl(*const fn (*anyopaque, u32, ?*i32) callconv(cc) HRESULT),
    .GetIDsOfNames = notImpl(*const fn (*anyopaque, ?[*]const ?[*:0]const u16, u32, ?[*]i32) callconv(cc) HRESULT),
    .Invoke = notImpl(*const fn (*anyopaque, ?*anyopaque, i32, u16, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*u32) callconv(cc) HRESULT),
    .GetDocumentation = infoDoc,
    .GetDllEntry = notImpl(*const fn (*anyopaque, i32, u32, ?*BSTR, ?*BSTR, ?*u16) callconv(cc) HRESULT),
    .GetRefTypeInfo = notImpl(*const fn (*anyopaque, u32, ?*?*anyopaque) callconv(cc) HRESULT),
    .AddressOfMember = notImpl(*const fn (*anyopaque, i32, u32, ?*?*anyopaque) callconv(cc) HRESULT),
    .CreateInstance = infoCreate,
    .GetMops = notImpl(*const fn (*anyopaque, i32, ?*BSTR) callconv(cc) HRESULT),
    .GetContainingTypeLib = infoLib,
    .ReleaseTypeAttr = infoReleaseAttr,
    .ReleaseFuncDesc = noRelease,
    .ReleaseVarDesc = noRelease,
};

fn infoQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (same(id, IID_IUnknown) or same(id, IID_ITypeInfo)) {
        _ = infoAddRef(p);
        out.* = p;
        return S_OK;
    }
    out.* = null;
    return E_NOINTERFACE;
}

fn infoAddRef(p: *anyopaque) callconv(cc) u32 {
    return @atomicRmw(u32, &Info.of(p).refs, .Add, 1, .monotonic) + 1;
}

fn infoRelease(p: *anyopaque) callconv(cc) u32 {
    const t = Info.of(p);
    const n = @atomicRmw(u32, &t.refs, .Sub, 1, .acq_rel) - 1;
    if (n == 0) {
        _ = libRelease(t.lib);
        a.destroy(t);
    }
    return n;
}

fn infoAttr(p: *anyopaque, out: ?*?*TYPEATTR) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    const t = Info.of(p);
    const l = t.lib;
    const i = t.index;
    const x = a.create(TYPEATTR) catch return E_OUTOFMEMORY;
    const elems = l.typeAt(i, 6);
    const impl = l.typeAt(i, 19);
    const ver = l.typeAt(i, 14);
    x.* = .{
        .guid = l.guidAt(l.typeAt(i, 11)),
        .lcid = l.u32At(12),
        .cbSizeInstance = l.typeAt(i, 20),
        .typekind = kindOf(l, i),
        .cFuncs = @truncate(elems),
        .cVars = @truncate(elems >> 16),
        .cImplTypes = @truncate(impl),
        .cbSizeVft = @truncate(impl >> 16),
        .cbAlignment = @intCast(@max(1, (l.typeAt(i, 0) >> 11) & 0x1F)),
        .wTypeFlags = @truncate(l.typeAt(i, 12)),
        .wMajorVerNum = @truncate(ver),
        .wMinorVerNum = @truncate(ver >> 16),
    };
    r.* = x;
    return S_OK;
}

fn infoReleaseAttr(_: *anyopaque, x: ?*TYPEATTR) callconv(cc) void {
    if (x) |t| a.destroy(t);
}

// MEMBERID_NIL (-1): the type's own documentation
fn infoDoc(p: *anyopaque, id: i32, name: ?*BSTR, doc: ?*BSTR, ctx: ?*u32, file: ?*BSTR) callconv(cc) HRESULT {
    const t = Info.of(p);
    if (id != -1) return TYPE_E_ELEMENTNOTFOUND;
    return docOf(t.lib, @intCast(t.index), name, doc, ctx, file);
}

fn infoLib(p: *anyopaque, out: ?*?*anyopaque, index: ?*u32) callconv(cc) HRESULT {
    const t = Info.of(p);
    if (out) |r| {
        _ = libAddRef(t.lib);
        r.* = t.lib;
    }
    if (index) |x| x.* = t.index;
    return S_OK;
}

var ole_t: ?*const zdos.ole_api.Api = null;

// A coclass's object (TKIND_COCLASS 5) through CoCreateInstance
fn infoCreate(p: *anyopaque, outer: ?*anyopaque, riid: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    r.* = null;
    const t = Info.of(p);
    // TYPE_E_WRONGTYPEKIND:
    if (kindOf(t.lib, t.index) != 5) return hr(0x800288C5);
    if (ole_t == null) ole_t = zdos.library(zdos.ole_api.Api, "OLE") catch return E_FAIL;
    const clsid = t.lib.guidAt(t.lib.typeAt(t.index, 11));
    return ole_t.?.CoCreateInstance(&clsid, outer, 1 | 4, riid orelse return E_INVALIDARG, r);
}

// LOADING

// REGKIND_DEFAULT 0 (registered when given a full path), REGISTER 1,
// NONE 2
pub fn LoadTypeLibEx(path: ?[*:0]const u16, kind: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    r.* = null;
    const p = path orelse return E_INVALIDARG;
    const res = load(p, r);
    if (res != S_OK) return res;
    const s = std.mem.span(p);
    const full = s.len > 2 and (s[1] == ':' or (s[0] == '\\' and s[1] == '\\'));
    if (kind == 1 or (kind == 0 and full)) {
        const reg = RegisterTypeLib(r.*, p, null);
        if (kind == 1 and reg != S_OK) {
            _ = libRelease(r.*.?);
            r.* = null;
            return reg;
        }
    }
    return S_OK;
}

pub fn LoadTypeLib(path: ?[*:0]const u16, out: ?*?*anyopaque) callconv(cc) HRESULT {
    return LoadTypeLibEx(path, 0, out);
}

pub fn LoadRegTypeLib(g: ?*const GUID, major: u16, minor: u16, lcid: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    r.* = null;
    var path: BSTR = null;
    const res = QueryPathOfRegTypeLib(g, major, minor, lcid, &path);
    if (res != S_OK) return res;
    defer ole.SysFreeString(path);
    return LoadTypeLibEx(@ptrCast(path), 2, r);
}

// THE REGISTRY: HKEY_CLASSES_ROOT\TypeLib\{guid}\<major>.<minor>
// with its name, FLAGS, HELPDIR and <lcid>\win32 or win64 (the
// file), and Interface\{iid} for its automation interfaces (the
// standard proxy, the library)

const root = zdos.advapi_api.HKEY_CLASSES_ROOT;

fn guidText(g: *const GUID, out: *[38]u8) []const u8 {
    _ = std.fmt.bufPrint(out, "{{{X:0>8}-{X:0>4}-{X:0>4}-{X:0>2}{X:0>2}-{X:0>2}{X:0>2}{X:0>2}{X:0>2}{X:0>2}{X:0>2}}}", .{
        g.Data1, g.Data2, g.Data3, g.Data4[0], g.Data4[1], g.Data4[2], g.Data4[3], g.Data4[4], g.Data4[5], g.Data4[6], g.Data4[7],
    }) catch {};
    return out;
}

// A REG_SZ at HKEY_CLASSES_ROOT\key (value: null for the default)
fn setText(key: []const u8, value: ?[]const u8, text: []const u16) bool {
    const ad = A() orelse return false;
    var wk: [260:0]u16 = undefined;
    const n = zdos.win32.toWide(key, wk[0..259]);
    wk[n] = 0;
    var wv: [32:0]u16 = undefined;
    if (value) |v| {
        const m = zdos.win32.toWide(v, wv[0..31]);
        wv[m] = 0;
    }
    var buf: [600]u16 = undefined;
    const k = @min(text.len, 599);
    @memcpy(buf[0..k], text[0..k]);
    buf[k] = 0;
    return ad.RegSetKeyValueW(root, &wk, if (value != null) &wv else null, 1, &buf, @intCast((k + 1) * 2)) == 0;
}

fn setAscii(key: []const u8, value: ?[]const u8, text: []const u8) bool {
    var w: [600]u16 = undefined;
    const n = zdos.win32.toWide(text, &w);
    return setText(key, value, w[0..n]);
}

fn libKey(g: *const GUID, major: u16, minor: u16, out: []u8) []const u8 {
    var t: [38]u8 = undefined;
    return std.fmt.bufPrint(out, "TypeLib\\{s}\\{x}.{x}", .{ guidText(g, &t), major, minor }) catch "";
}

const TKIND_INTERFACE = 3;
const TKIND_DISPATCH = 4;
const TYPEFLAG_FDUAL = 0x40;
const TYPEFLAG_FOLEAUTOMATION = 0x100;

pub fn RegisterTypeLib(tl: ?*anyopaque, path: ?[*:0]const u16, help: ?[*:0]const u16) callconv(cc) HRESULT {
    const p = tl orelse return E_INVALIDARG;
    if (@intFromPtr(@as(*const *const LibVtbl, @ptrCast(@alignCast(p))).*) != @intFromPtr(&lib_vtbl)) return E_NOTIMPL;
    const l = Lib.of(p);
    const file = if (path) |x| std.mem.span(x) else l.path;
    const g = l.guidAt(l.u32At(8));
    const ver = l.u32At(24);
    const major: u16 = @truncate(ver);
    const minor: u16 = @truncate(ver >> 16);
    var kb: [160]u8 = undefined;
    const key = libKey(&g, major, minor, &kb);
    var sub: [200]u8 = undefined;
    // its name: the help string, else the library's name:
    const name = l.stringAt(l.u32At(36)) orelse l.nameAt(l.u32At(56));
    if (!setAscii(key, null, name)) return TYPE_E_REGISTRYACCESS;
    var fl: [16]u8 = undefined;
    _ = setAscii(std.fmt.bufPrint(&sub, "{s}\\FLAGS", .{key}) catch "", null, std.fmt.bufPrint(&fl, "{d}", .{l.u32At(28) & 0xFFFF}) catch "0");
    var dir: []const u16 = if (help) |h| std.mem.span(h) else file;
    if (help == null) dir = if (std.mem.lastIndexOfScalar(u16, file, '\\')) |cut| file[0..cut] else file[0..0];
    _ = setText(std.fmt.bufPrint(&sub, "{s}\\HELPDIR", .{key}) catch "", null, dir);
    const sys: []const u8 = switch (l.u32At(20) & 0xF) {
        0 => "win16",
        2 => "mac",
        3 => "win64",
        else => "win32",
    };
    if (!setText(std.fmt.bufPrint(&sub, "{s}\\{x}\\{s}", .{ key, l.u32At(12), sys }) catch "", null, file)) return TYPE_E_REGISTRYACCESS;
    // the automation interfaces:
    var lt: [38]u8 = undefined;
    _ = guidText(&g, &lt);
    var ps: [38]u8 = undefined;
    _ = guidText(&PSOAInterface, &ps);
    var vb: [16]u8 = undefined;
    const vtext = std.fmt.bufPrint(&vb, "{x}.{x}", .{ major, minor }) catch "1.0";
    var i: u32 = 0;
    while (i < l.types) : (i += 1) {
        const kind = kindOf(l, i);
        const flags = l.typeAt(i, 12);
        if (kind != TKIND_DISPATCH and !(kind == TKIND_INTERFACE and flags & (TYPEFLAG_FDUAL | TYPEFLAG_FOLEAUTOMATION) != 0)) continue;
        const iid = l.guidAt(l.typeAt(i, 11));
        var it: [38]u8 = undefined;
        var ik: [64]u8 = undefined;
        const ikey = std.fmt.bufPrint(&ik, "Interface\\{s}", .{guidText(&iid, &it)}) catch continue;
        _ = setAscii(ikey, null, l.nameAt(l.typeAt(i, 13)));
        _ = setAscii(std.fmt.bufPrint(&sub, "{s}\\ProxyStubClsid", .{ikey}) catch continue, null, &ps);
        _ = setAscii(std.fmt.bufPrint(&sub, "{s}\\ProxyStubClsid32", .{ikey}) catch continue, null, &ps);
        _ = setAscii(std.fmt.bufPrint(&sub, "{s}\\TypeLib", .{ikey}) catch continue, null, &lt);
        _ = setAscii(std.fmt.bufPrint(&sub, "{s}\\TypeLib", .{ikey}) catch continue, "Version", vtext);
    }
    return S_OK;
}

fn deleteTree(key: []const u8) void {
    const ad = A() orelse return;
    var wk: [260:0]u16 = undefined;
    const n = zdos.win32.toWide(key, wk[0..259]);
    wk[n] = 0;
    _ = ad.RegDeleteTreeW(root, &wk);
    _ = ad.RegDeleteKeyW(root, &wk);
}

pub fn UnRegisterTypeLib(g: ?*const GUID, major: u16, minor: u16, lcid: u32, _: u32) callconv(cc) HRESULT {
    const id = g orelse return E_INVALIDARG;
    // its interfaces first (the library read from where it's registered):
    var tl: ?*anyopaque = null;
    if (LoadRegTypeLib(id, major, minor, lcid, &tl) == S_OK) {
        const l = Lib.of(tl.?);
        var i: u32 = 0;
        while (i < l.types) : (i += 1) {
            const kind = kindOf(l, i);
            if (kind != TKIND_DISPATCH and kind != TKIND_INTERFACE) continue;
            const iid = l.guidAt(l.typeAt(i, 11));
            var it: [38]u8 = undefined;
            var ik: [64]u8 = undefined;
            deleteTree(std.fmt.bufPrint(&ik, "Interface\\{s}", .{guidText(&iid, &it)}) catch continue);
        }
        _ = libRelease(tl.?);
    }
    var kb: [160]u8 = undefined;
    const key = libKey(id, major, minor, &kb);
    const ad = A() orelse return TYPE_E_REGISTRYACCESS;
    var wk: [260:0]u16 = undefined;
    const n = zdos.win32.toWide(key, wk[0..259]);
    wk[n] = 0;
    var h: zdos.advapi_api.HKEY = 0;
    if (ad.RegOpenKeyExW(root, &wk, 0, 0x20019, &h) != 0) return TYPE_E_LIBNOTREGISTERED;
    _ = ad.RegCloseKey(h);
    deleteTree(key);
    // the library's key when no version is left:
    var t: [38]u8 = undefined;
    var lk: [64]u8 = undefined;
    const top = std.fmt.bufPrint(&lk, "TypeLib\\{s}", .{guidText(id, &t)}) catch return S_OK;
    var wt: [80:0]u16 = undefined;
    const m = zdos.win32.toWide(top, wt[0..79]);
    wt[m] = 0;
    if (ad.RegOpenKeyExW(root, &wt, 0, 0x20019, &h) == 0) {
        var name: [32]u16 = undefined;
        var len: u32 = name.len;
        const empty = ad.RegEnumKeyExW(h, 0, &name, &len, null, null, null, null) != 0;
        _ = ad.RegCloseKey(h);
        if (empty) _ = ad.RegDeleteKeyW(root, &wt);
    }
    return S_OK;
}

fn readText(key: []const u8, out: []u16) ?usize {
    const ad = A() orelse return null;
    var wk: [260:0]u16 = undefined;
    const n = zdos.win32.toWide(key, wk[0..259]);
    wk[n] = 0;
    var size: u32 = @intCast(out.len * 2);
    if (ad.RegGetValueW(root, &wk, null, 0x2, null, out.ptr, &size) != 0) return null;
    return std.mem.indexOfScalar(u16, out[0 .. size / 2], 0) orelse size / 2;
}

fn hexOf(s: []const u16) ?u32 {
    var x: u32 = 0;
    if (s.len == 0 or s.len > 8) return null;
    for (s) |c| {
        const d: u32 = switch (c) {
            '0'...'9' => c - '0',
            'a'...'f' => c - 'a' + 10,
            'A'...'F' => c - 'A' + 10,
            else => return null,
        };
        x = x * 16 + d;
    }
    return x;
}

// The file of a registered library: the major version asked, the
// highest minor one at least the one asked; its locale, else the
// neutral one (0), else 9 (English)
pub fn QueryPathOfRegTypeLib(g: ?*const GUID, major: u16, minor: u16, lcid: u32, out: ?*BSTR) callconv(cc) HRESULT {
    const id = g orelse return E_INVALIDARG;
    const r = out orelse return E_INVALIDARG;
    r.* = null;
    const ad = A() orelse return TYPE_E_REGISTRYACCESS;
    var t: [38]u8 = undefined;
    var lk: [64]u8 = undefined;
    const top = std.fmt.bufPrint(&lk, "TypeLib\\{s}", .{guidText(id, &t)}) catch return E_FAIL;
    var wt: [80:0]u16 = undefined;
    const m = zdos.win32.toWide(top, wt[0..79]);
    wt[m] = 0;
    var h: zdos.advapi_api.HKEY = 0;
    if (ad.RegOpenKeyExW(root, &wt, 0, 0x20019, &h) != 0) return TYPE_E_LIBNOTREGISTERED;
    var best: ?u16 = null;
    var i: u32 = 0;
    while (i < 256) : (i += 1) {
        var name: [32]u16 = undefined;
        var len: u32 = name.len;
        if (ad.RegEnumKeyExW(h, i, &name, &len, null, null, null, null) != 0) break;
        const v = name[0..len];
        const dot = std.mem.indexOfScalar(u16, v, '.') orelse continue;
        const ma = hexOf(v[0..dot]) orelse continue;
        const mi = hexOf(v[dot + 1 ..]) orelse continue;
        if (ma != major or mi < minor or mi > 0xFFFF) continue;
        if (best == null or mi > best.?) best = @intCast(mi);
    }
    _ = ad.RegCloseKey(h);
    const mi = best orelse return TYPE_E_LIBNOTREGISTERED;
    var kb: [160]u8 = undefined;
    const key = libKey(id, major, mi, &kb);
    const sys: []const u8 = if (@sizeOf(usize) == 8) "win64" else "win32";
    var path: [520]u16 = undefined;
    for ([_]u32{ lcid, lcid & 0x3FF, 0, 9 }) |lc| {
        for ([_][]const u8{ sys, "win32", "win64" }) |s| {
            var sub: [200]u8 = undefined;
            const k = std.fmt.bufPrint(&sub, "{s}\\{x}\\{s}", .{ key, lc, s }) catch continue;
            if (readText(k, &path)) |n| {
                r.* = ole.SysAllocStringLen(&path, @intCast(n)) orelse return E_OUTOFMEMORY;
                return S_OK;
            }
        }
    }
    return TYPE_E_LIBNOTREGISTERED;
}
