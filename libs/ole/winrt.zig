// WINDOWS RUNTIME BASICS (combase's): counted, shared, immutable
// HSTRINGs (a reference string lives in its caller's header), the
// activation factories a program registers (no Windows Runtime
// classes of the system's here), restricted error info.
const std = @import("std");
const zdos = @import("zdos");
const b = @import("base.zig");
const com = @import("com.zig");
const cc = b.cc;
const GUID = b.GUID;
const HRESULT = b.HRESULT;
const a = zdos.allocator;

const REGDB_E_CLASSNOTREG = zdos.win32.REGDB_E_CLASSNOTREG;
const E_BOUNDS = b.hr(0x8000000B);
const E_STRING_NOT_NULL_TERMINATED = b.hr(0x80000017);

// THE STRING: flags (1: a reference), length, the units, references;
// an owned string's units follow it. The empty string is null.
const Str = extern struct {
    flags: u32,
    len: u32,
    units: [*]const u16,
    refs: u32,
};
const reference = 1;

const HSTRING = zdos.ole_api.HSTRING;
const PFN = zdos.ole_api.PFNGETACTIVATIONFACTORY;

fn S(h: HSTRING) ?*Str {
    return @ptrCast(@alignCast(h));
}

comptime {
    // HSTRING_HEADER is 20 bytes on 32-bit CPUs, 24 on 64-bit
    std.debug.assert(@sizeOf(Str) <= if (@sizeOf(usize) == 8) 24 else 20);
}

fn make(text_in: []const u16) ?*Str {
    const raw = b.alloc(@sizeOf(Str) + (text_in.len + 1) * 2) orelse return null;
    const s: *Str = @ptrCast(@alignCast(raw));
    const text: [*]u16 = @ptrCast(@alignCast(raw + @sizeOf(Str)));
    @memcpy(text[0..text_in.len], text_in);
    text[text_in.len] = 0;
    s.* = .{ .flags = 0, .len = @intCast(text_in.len), .units = text, .refs = 1 };
    return s;
}

fn units(h: HSTRING) []const u16 {
    const s = S(h) orelse return &.{};
    return s.units[0..s.len];
}

fn ret(out: ?*HSTRING, u: []const u16) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    if (u.len == 0) return b.S_OK;
    o.* = make(u) orelse return b.E_OUTOFMEMORY;
    return b.S_OK;
}

pub fn WindowsCreateString(src: ?[*]const u16, len: u32, out: ?*HSTRING) callconv(cc) HRESULT {
    if (len > 0 and src == null) return b.E_POINTER;
    return ret(out, if (len == 0) &.{} else src.?[0..len]);
}

pub fn WindowsCreateStringReference(src: ?[*]const u16, len: u32, header: ?*anyopaque, out: ?*HSTRING) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    const hd = header orelse return b.E_INVALIDARG;
    o.* = null;
    if (len == 0) return b.S_OK;
    const s = src orelse return b.E_POINTER;
    if (s[len] != 0) return E_STRING_NOT_NULL_TERMINATED;
    const st: *Str = @ptrCast(@alignCast(hd));
    st.* = .{ .flags = reference, .len = len, .units = s, .refs = 0 };
    o.* = st;
    return b.S_OK;
}

pub fn WindowsDeleteString(h: HSTRING) callconv(cc) HRESULT {
    const s = S(h) orelse return b.S_OK;
    if (s.flags & reference != 0) return b.S_OK;
    if (b.decr(&s.refs) == 0) b.free(s);
    return b.S_OK;
}

// An owned string is shared; a reference one copied
pub fn WindowsDuplicateString(h: HSTRING, out: ?*HSTRING) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    const s = S(h) orelse {
        o.* = null;
        return b.S_OK;
    };
    if (s.flags & reference != 0) return ret(o, units(h));
    _ = b.incr(&s.refs);
    o.* = s;
    return b.S_OK;
}

pub fn WindowsGetStringLen(h: HSTRING) callconv(cc) u32 {
    return if (S(h)) |s| s.len else 0;
}

const empty = [_:0]u16{};

pub fn WindowsGetStringRawBuffer(h: HSTRING, len: ?*u32) callconv(cc) [*:0]const u16 {
    if (len) |l| l.* = WindowsGetStringLen(h);
    const s = S(h) orelse return &empty;
    return @ptrCast(s.units);
}

pub fn WindowsIsStringEmpty(h: HSTRING) callconv(cc) i32 {
    return @intFromBool(WindowsGetStringLen(h) == 0);
}

pub fn WindowsStringHasEmbeddedNull(h: HSTRING, out: ?*i32) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = @intFromBool(std.mem.indexOfScalar(u16, units(h), 0) != null);
    return b.S_OK;
}

pub fn WindowsCompareStringOrdinal(x: HSTRING, y: HSTRING, out: ?*i32) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = switch (std.mem.order(u16, units(x), units(y))) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    };
    return b.S_OK;
}

pub fn WindowsConcatString(x: HSTRING, y: HSTRING, out: ?*HSTRING) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    if (x == null) return WindowsDuplicateString(y, o);
    if (y == null) return WindowsDuplicateString(x, o);
    const both = std.mem.concat(a, u16, &.{ units(x), units(y) }) catch return b.E_OUTOFMEMORY;
    defer a.free(both);
    return ret(o, both);
}

pub fn WindowsSubstring(h: HSTRING, start: u32, out: ?*HSTRING) callconv(cc) HRESULT {
    const u = units(h);
    if (start > u.len) return E_BOUNDS;
    return ret(out, u[start..]);
}

pub fn WindowsSubstringWithSpecifiedLength(h: HSTRING, start: u32, len: u32, out: ?*HSTRING) callconv(cc) HRESULT {
    const u = units(h);
    if (start > u.len or len > u.len - start) return E_BOUNDS;
    return ret(out, u[start..][0..len]);
}

pub fn WindowsTrimStringStart(h: HSTRING, trim: HSTRING, out: ?*HSTRING) callconv(cc) HRESULT {
    if (trim == null) return b.E_INVALIDARG;
    return ret(out, std.mem.trimLeft(u16, units(h), units(trim)));
}

pub fn WindowsTrimStringEnd(h: HSTRING, trim: HSTRING, out: ?*HSTRING) callconv(cc) HRESULT {
    if (trim == null) return b.E_INVALIDARG;
    return ret(out, std.mem.trimRight(u16, units(h), units(trim)));
}

pub fn WindowsReplaceString(h: HSTRING, find: HSTRING, with: HSTRING, out: ?*HSTRING) callconv(cc) HRESULT {
    if (find == null) return b.E_INVALIDARG;
    const r = std.mem.replaceOwned(u16, a, units(h), units(find), units(with)) catch return b.E_OUTOFMEMORY;
    defer a.free(r);
    return ret(out, r);
}

// A buffer filled by the caller, then made a string (its header is
// the string's)
pub fn WindowsPreallocateStringBuffer(len: u32, buf: ?*?[*]u16, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const bp = buf orelse return b.E_POINTER;
    const o = out orelse return b.E_POINTER;
    bp.* = null;
    o.* = null;
    if (len == 0) {
        bp.* = @constCast(@ptrCast(&empty));
        return b.S_OK;
    }
    const raw = b.alloc(@sizeOf(Str) + (@as(usize, len) + 1) * 2) orelse return b.E_OUTOFMEMORY;
    const s: *Str = @ptrCast(@alignCast(raw));
    const text: [*]u16 = @ptrCast(@alignCast(raw + @sizeOf(Str)));
    s.* = .{ .flags = 0, .len = len, .units = text, .refs = 1 };
    bp.* = text;
    o.* = s;
    return b.S_OK;
}

pub fn WindowsPromoteStringBuffer(buf: ?*anyopaque, out: ?*HSTRING) callconv(cc) HRESULT {
    const o = out orelse return b.E_POINTER;
    o.* = null;
    const s: *Str = @ptrCast(@alignCast(buf orelse return b.S_OK));
    if (s.units[s.len] != 0) return b.E_INVALIDARG;
    o.* = s;
    return b.S_OK;
}

pub fn WindowsDeleteStringBuffer(buf: ?*anyopaque) callconv(cc) HRESULT {
    b.free(buf);
    return b.S_OK;
}

pub fn WindowsInspectString(h: usize, _: u16, _: ?*anyopaque, _: ?*anyopaque, len: ?*u32, at: ?*usize) callconv(cc) HRESULT {
    const s: HSTRING = @ptrFromInt(h);
    if (len) |l| l.* = WindowsGetStringLen(s);
    if (at) |p| p.* = if (S(s)) |x| @intFromPtr(x.units) else @intFromPtr(&empty);
    return b.S_OK;
}

// INITIALIZING: COM's one start

pub fn RoInitialize(kind: u32) callconv(cc) HRESULT {
    return @import("../ole.zig").CoInitializeEx(null, if (kind == 1) 0 else 2);
}

pub fn RoUninitialize() callconv(cc) void {
    @import("../ole.zig").CoUninitialize();
}

// ACTIVATION FACTORIES the program registers, by class name;
// ActivateInstance is slot 6 of IActivationFactory

const Factory = struct { name: []u16, get: *const fn (HSTRING, *?*anyopaque) callconv(cc) HRESULT, cookie: usize };
var factories: std.ArrayListUnmanaged(Factory) = .empty;
var next_cookie: usize = 1;
var lock: b.Lock = .{};
const IID_IActivationFactory = b.guid(0x00000035, 0, 0, .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 });

pub fn RoRegisterActivationFactories(names: ?[*]const HSTRING, getters: ?[*]const PFN, count: u32, cookie: ?*usize) callconv(cc) HRESULT {
    const n = names orelse return b.E_INVALIDARG;
    const g = getters orelse return b.E_INVALIDARG;
    const c = cookie orelse return b.E_INVALIDARG;
    lock.lock();
    defer lock.unlock();
    const id = next_cookie;
    for (0..count) |i| {
        const copy = a.dupe(u16, units(n[i])) catch return b.E_OUTOFMEMORY;
        factories.append(a, .{ .name = copy, .get = g[i] orelse return b.E_INVALIDARG, .cookie = id }) catch {
            a.free(copy);
            return b.E_OUTOFMEMORY;
        };
    }
    next_cookie += 1;
    c.* = id;
    return b.S_OK;
}

pub fn RoRevokeActivationFactories(cookie: usize) callconv(cc) void {
    lock.lock();
    defer lock.unlock();
    var i: usize = 0;
    while (i < factories.items.len) {
        if (factories.items[i].cookie == cookie) {
            a.free(factories.swapRemove(i).name);
        } else i += 1;
    }
}

pub fn RoGetActivationFactory(name: HSTRING, riid: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    const id = riid orelse return b.E_INVALIDARG;
    lock.lock();
    const get = for (factories.items) |f| {
        if (std.mem.eql(u16, f.name, units(name))) break f.get;
    } else null;
    lock.unlock();
    const g = get orelse return REGDB_E_CLASSNOTREG;
    var f: ?*anyopaque = null;
    const r = g(name, &f);
    if (r < 0) return r;
    defer _ = b.release(f.?);
    return b.query(f.?, id.*, o);
}

pub fn RoActivateInstance(name: HSTRING, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    var f: ?*anyopaque = null;
    const r = RoGetActivationFactory(name, &IID_IActivationFactory, &f);
    if (r < 0) return r;
    defer _ = b.release(f.?);
    return b.method(*const fn (*anyopaque, *?*anyopaque) callconv(cc) HRESULT, f.?, 6)(f.?, o);
}

// ERRORS: no debugger takes the reports (FALSE: not reported)

pub fn RoOriginateError(_: HRESULT, _: HSTRING) callconv(cc) i32 {
    return 0;
}

pub fn RoOriginateErrorW(_: HRESULT, _: u32, _: ?[*]const u16) callconv(cc) i32 {
    return 0;
}

pub fn RoTransformError(_: HRESULT, _: HRESULT, _: HSTRING) callconv(cc) i32 {
    return 0;
}

pub fn RoTransformErrorW(_: HRESULT, _: HRESULT, _: u32, _: ?[*]const u16) callconv(cc) i32 {
    return 0;
}

var restricted: ?*anyopaque = null;

pub fn SetRestrictedErrorInfo(info: ?*anyopaque) callconv(cc) HRESULT {
    if (info) |i| _ = b.addRef(i);
    const old = @atomicRmw(?*anyopaque, &restricted, .Xchg, info, .acq_rel);
    if (old) |x| _ = b.release(x);
    return b.S_OK;
}

pub fn GetRestrictedErrorInfo(out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_POINTER;
    o.* = @atomicRmw(?*anyopaque, &restricted, .Xchg, null, .acq_rel);
    return if (o.* == null) b.S_FALSE else b.S_OK;
}

// THE APARTMENT: one; its shutdown is the program's end (callbacks
// kept, never called)

pub fn RoGetApartmentIdentifier(out: ?*u64) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    var kind: i32 = 0;
    var q: i32 = 0;
    const r = com.CoGetApartmentType(&kind, &q);
    if (r < 0) return r;
    o.* = 1;
    return b.S_OK;
}

pub fn RoRegisterForApartmentShutdown(cb: ?*anyopaque, id: ?*u64, cookie: ?*usize) callconv(cc) HRESULT {
    const c = cb orelse return b.E_INVALIDARG;
    const i = id orelse return b.E_INVALIDARG;
    const k = cookie orelse return b.E_INVALIDARG;
    const r = RoGetApartmentIdentifier(i);
    if (r < 0) return r;
    _ = b.addRef(c);
    k.* = @intFromPtr(c);
    return b.S_OK;
}

pub fn RoUnregisterForApartmentShutdown(cookie: usize) callconv(cc) HRESULT {
    if (cookie == 0) return b.E_INVALIDARG;
    _ = b.release(@ptrFromInt(cookie));
    return b.S_OK;
}
