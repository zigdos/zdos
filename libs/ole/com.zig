// COM'S OBJECTS AND TABLES: classes a program registers, the Running
// Object Table, bind contexts, file, item and composite monikers,
// marshaling in one process (an object's address in a stream),
// apartments' answers, error info, OLE's run and advise helpers.
// One apartment serves the program (as one start serves all).
const std = @import("std");
const zdos = @import("zdos");
const b = @import("base.zig");
const streams = @import("streams.zig");
const storage = @import("storage.zig");
const cc = b.cc;
const GUID = b.GUID;
const HRESULT = b.HRESULT;
const a = zdos.allocator;
const FILETIME = zdos.kernel_api.FILETIME;

const REGDB_E_CLASSNOTREG = zdos.win32.REGDB_E_CLASSNOTREG;
const CO_E_OBJNOTREG = b.hr(0x800401FB);
const CO_E_NOTINITIALIZED = b.hr(0x800401F0);
const MK_E_UNAVAILABLE = b.hr(0x800401E3);
const MK_E_SYNTAX = b.hr(0x800401E4);
const MK_E_NOOBJECT = b.hr(0x800401E5);
const MK_E_NEEDGENERIC = b.hr(0x800401E2);
const MK_E_NOINVERSE = b.hr(0x800401EC);
const MK_E_NOPREFIX = b.hr(0x800401EE);
const MK_S_REDUCED_TO_SELF = b.hr(0x000401E2);
const MK_S_US = b.hr(0x000401E6);
const MK_S_MONIKERALREADYREGISTERED = b.hr(0x000401E7);
const RPC_E_CALL_COMPLETE = b.hr(0x80010117);
const RPC_S_CALLPENDING = b.hr(0x80010115);
const OLE_E_BLANK = b.hr(0x80040007);
const OLE_E_ADVISENOTSUPPORTED = b.hr(0x80040003);
const OLE_E_NOCONNECTION = b.hr(0x80040004);
const OLE_E_STATIC = b.hr(0x8004000B);
const OLEOBJ_E_NOVERBS = b.hr(0x80040180);
const CO_E_MARSHAL_DATA = b.hr(0x80004022); // CO_E_OBJNOTCONNECTED-like
const E_PENDING = zdos.win32.E_PENDING;

fn starts() u32 {
    return @atomicLoad(u32, &@import("../ole.zig").starts, .monotonic);
}

// CLASSES THE PROGRAM REGISTERS (CoRegisterClassObject): asked first
// by CoGetClassObject

const Class = struct { clsid: GUID, obj: *anyopaque, cookie: u32, suspended: bool };
var classes: std.ArrayListUnmanaged(Class) = .empty;
var next_cookie: u32 = 1;
var lock: b.Lock = .{};
const REGCLS_SUSPENDED = 4;

pub fn CoRegisterClassObject(clsid: ?*const GUID, obj: ?*anyopaque, _: u32, flags: u32, cookie: ?*u32) callconv(cc) HRESULT {
    const c = clsid orelse return b.E_INVALIDARG;
    const o = obj orelse return b.E_INVALIDARG;
    const out = cookie orelse return b.E_INVALIDARG;
    lock.lock();
    defer lock.unlock();
    const n = next_cookie;
    classes.append(a, .{ .clsid = c.*, .obj = o, .cookie = n, .suspended = flags & REGCLS_SUSPENDED != 0 }) catch return b.E_OUTOFMEMORY;
    next_cookie += 1;
    _ = b.addRef(o);
    out.* = n;
    return b.S_OK;
}

pub fn CoRevokeClassObject(cookie: u32) callconv(cc) HRESULT {
    lock.lock();
    for (classes.items, 0..) |c, i| if (c.cookie == cookie) {
        _ = classes.swapRemove(i);
        lock.unlock();
        _ = b.release(c.obj);
        return b.S_OK;
    };
    lock.unlock();
    return CO_E_OBJNOTREG;
}

pub fn CoResumeClassObjects() callconv(cc) HRESULT {
    lock.lock();
    defer lock.unlock();
    for (classes.items) |*c| c.suspended = false;
    return b.S_OK;
}

pub fn CoSuspendClassObjects() callconv(cc) HRESULT {
    lock.lock();
    defer lock.unlock();
    for (classes.items) |*c| c.suspended = true;
    return b.S_OK;
}

// The registered class's object as id, or null (not registered)
pub fn registered(clsid: *const GUID, id: *const GUID, out: *?*anyopaque) ?HRESULT {
    lock.lock();
    const obj = for (classes.items) |c| {
        if (!c.suspended and std.meta.eql(c.clsid, clsid.*)) {
            _ = b.addRef(c.obj);
            break c.obj;
        }
    } else null;
    lock.unlock();
    const o = obj orelse return null;
    defer _ = b.release(o);
    return b.query(o, id.*, out);
}

var server_refs: u32 = 0;

pub fn CoAddRefServerProcess() callconv(cc) u32 {
    return b.incr(&server_refs);
}

pub fn CoReleaseServerProcess() callconv(cc) u32 {
    if (@atomicLoad(u32, &server_refs, .monotonic) == 0) return 0;
    const n = b.decr(&server_refs);
    if (n == 0) _ = CoSuspendClassObjects();
    return n;
}

// TREAT AS: HKEY_CLASSES_ROOT\CLSID\{old}\TreatAs

fn clsidKey(g: *const GUID, tail: []const u8, out: []u8) []const u8 {
    var t: [38]u8 = undefined;
    _ = b.guidText(g, &t);
    return std.fmt.bufPrint(out, "CLSID\\{s}{s}", .{ &t, tail }) catch "";
}

pub fn CoGetTreatAsClass(old: ?*const GUID, out: ?*GUID) callconv(cc) HRESULT {
    const g = old orelse return b.E_INVALIDARG;
    const o = out orelse return b.E_INVALIDARG;
    o.* = g.*;
    var kb: [80]u8 = undefined;
    var v: [64]u16 = undefined;
    const n = b.classesText(clsidKey(g, "\\TreatAs", &kb), null, &v) orelse return b.S_FALSE;
    o.* = b.parseGuid(v[0..n]) orelse return b.S_FALSE;
    return b.S_OK;
}

pub fn CoTreatAsClass(old: ?*const GUID, new: ?*const GUID) callconv(cc) HRESULT {
    const g = old orelse return b.E_INVALIDARG;
    const ad = b.A() orelse return b.E_FAIL;
    var kb: [80]u8 = undefined;
    var wk: [80]u16 = undefined;
    const k = clsidKey(g, "", &kb);
    const n = zdos.win32.toWide(k, wk[0..79]);
    wk[n] = 0;
    const tv = std.unicode.utf8ToUtf16LeStringLiteral("TreatAs");
    const remove = if (new) |nw| std.meta.eql(nw.*, std.mem.zeroes(GUID)) or std.meta.eql(nw.*, g.*) else true;
    const root = zdos.advapi_api.HKEY_CLASSES_ROOT;
    if (remove) {
        var h: zdos.advapi_api.HKEY = 0;
        if (ad.RegOpenKeyExW(root, @ptrCast(&wk), 0, 0xF003F, &h) != 0) return REGDB_E_CLASSNOTREG;
        _ = ad.RegDeleteKeyW(h, tv);
        _ = ad.RegCloseKey(h);
        return b.S_OK;
    }
    var t: [38]u8 = undefined;
    _ = b.guidText(new.?, &t);
    var tw: [39]u16 = undefined;
    _ = zdos.win32.toWide(&t, tw[0..38]);
    tw[38] = 0;
    var sub: [96]u16 = undefined;
    @memcpy(sub[0..n], wk[0..n]);
    sub[n] = '\\';
    @memcpy(sub[n + 1 ..][0..7], tv[0..7]);
    sub[n + 8] = 0;
    if (ad.RegSetKeyValueW(root, @ptrCast(&sub), null, 1, &tw, 39 * 2) != 0) return b.E_ACCESSDENIED;
    return b.S_OK;
}

// LIFETIMES: no other processes hold this one's objects

pub fn CoLockObjectExternal(obj: ?*anyopaque, lock_it: i32, _: i32) callconv(cc) HRESULT {
    const o = obj orelse return b.E_INVALIDARG;
    if (lock_it != 0) _ = b.addRef(o) else _ = b.release(o);
    return b.S_OK;
}

pub fn CoDisconnectObject(_: ?*anyopaque, _: u32) callconv(cc) HRESULT {
    return b.S_OK;
}

// Libraries stay until the program ends (KERNEL's FreeLibrary)
pub fn CoFreeUnusedLibraries() callconv(cc) void {}

pub fn CoFreeUnusedLibrariesEx(_: u32, _: u32) callconv(cc) void {}

pub fn CoFreeAllLibraries() callconv(cc) void {}

pub fn IsEqualGUID(x: ?*const GUID, y: ?*const GUID) callconv(cc) i32 {
    const p = x orelse return 0;
    const q = y orelse return 0;
    return @intFromBool(std.meta.eql(p.*, q.*));
}

// THE RUNNING OBJECT TABLE

const Running = struct { cookie: u32, obj: *anyopaque, mk: *anyopaque, time: u64 };
var running: std.ArrayListUnmanaged(Running) = .empty;
var rot_cookie: u32 = 1;

const RotVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    Register: *const fn (*anyopaque, u32, ?*anyopaque, ?*anyopaque, ?*u32) callconv(cc) HRESULT,
    Revoke: *const fn (*anyopaque, u32) callconv(cc) HRESULT,
    IsRunning: *const fn (*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    GetObject: *const fn (*anyopaque, ?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    NoteChangeTime: *const fn (*anyopaque, u32, ?*const FILETIME) callconv(cc) HRESULT,
    GetTimeOfLastChange: *const fn (*anyopaque, ?*anyopaque, ?*FILETIME) callconv(cc) HRESULT,
    EnumRunning: *const fn (*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
};

const Static = extern struct { vtbl: *const anyopaque };
var rot = Static{ .vtbl = &rot_vtbl };

const rot_vtbl: RotVtbl = .{
    .QueryInterface = rotQuery,
    .AddRef = staticRef,
    .Release = staticRef,
    .Register = rotRegister,
    .Revoke = rotRevoke,
    .IsRunning = rotIsRunning,
    .GetObject = rotGetObject,
    .NoteChangeTime = rotNoteChange,
    .GetTimeOfLastChange = rotLastChange,
    .EnumRunning = rotEnum,
};

fn staticRef(_: *anyopaque) callconv(cc) u32 {
    return 1;
}

fn rotQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, b.IID_IRunningObjectTable)) {
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn now() u64 {
    var ft: FILETIME = .{};
    if (b.K()) |k| k.GetSystemTimeAsFileTime(&ft);
    return @as(u64, ft.dwHighDateTime) << 32 | ft.dwLowDateTime;
}

fn same(mk: *anyopaque, other: *anyopaque) bool {
    const is_equal = b.method(*const fn (*anyopaque, ?*anyopaque) callconv(cc) HRESULT, mk, 13);
    return is_equal(mk, other) == b.S_OK;
}

// Index of mk's entry (lock held)
fn findRunning(mk: *anyopaque) ?usize {
    for (running.items, 0..) |r, i| if (same(r.mk, mk)) return i;
    return null;
}

fn rotRegister(_: *anyopaque, _: u32, obj: ?*anyopaque, mk: ?*anyopaque, cookie: ?*u32) callconv(cc) HRESULT {
    const o = obj orelse return b.E_INVALIDARG;
    const m = mk orelse return b.E_INVALIDARG;
    const out = cookie orelse return b.E_INVALIDARG;
    lock.lock();
    defer lock.unlock();
    const already = findRunning(m) != null;
    const n = rot_cookie;
    running.append(a, .{ .cookie = n, .obj = o, .mk = m, .time = now() }) catch return b.E_OUTOFMEMORY;
    rot_cookie += 1;
    _ = b.addRef(o);
    _ = b.addRef(m);
    out.* = n;
    return if (already) MK_S_MONIKERALREADYREGISTERED else b.S_OK;
}

fn rotRevoke(_: *anyopaque, cookie: u32) callconv(cc) HRESULT {
    lock.lock();
    for (running.items, 0..) |r, i| if (r.cookie == cookie) {
        _ = running.orderedRemove(i);
        lock.unlock();
        _ = b.release(r.obj);
        _ = b.release(r.mk);
        return b.S_OK;
    };
    lock.unlock();
    return b.E_INVALIDARG;
}

fn rotIsRunning(_: *anyopaque, mk: ?*anyopaque) callconv(cc) HRESULT {
    const m = mk orelse return b.E_INVALIDARG;
    lock.lock();
    defer lock.unlock();
    return if (findRunning(m) != null) b.S_OK else b.S_FALSE;
}

fn rotGetObject(_: *anyopaque, mk: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const m = mk orelse return b.E_INVALIDARG;
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    lock.lock();
    defer lock.unlock();
    const i = findRunning(m) orelse return MK_E_UNAVAILABLE;
    o.* = running.items[i].obj;
    _ = b.addRef(running.items[i].obj);
    return b.S_OK;
}

fn rotNoteChange(_: *anyopaque, cookie: u32, t: ?*const FILETIME) callconv(cc) HRESULT {
    const ft = t orelse return b.E_INVALIDARG;
    lock.lock();
    defer lock.unlock();
    for (running.items) |*r| if (r.cookie == cookie) {
        r.time = @as(u64, ft.dwHighDateTime) << 32 | ft.dwLowDateTime;
        return b.S_OK;
    };
    return b.E_INVALIDARG;
}

fn rotLastChange(_: *anyopaque, mk: ?*anyopaque, out: ?*FILETIME) callconv(cc) HRESULT {
    const m = mk orelse return b.E_INVALIDARG;
    const o = out orelse return b.E_INVALIDARG;
    lock.lock();
    defer lock.unlock();
    const i = findRunning(m) orelse return MK_E_UNAVAILABLE;
    const t = running.items[i].time;
    o.* = .{ .dwLowDateTime = @truncate(t), .dwHighDateTime = @truncate(t >> 32) };
    return b.S_OK;
}

// IEnumMoniker over a snapshot of the table's monikers
const EnumVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    Next: *const fn (*anyopaque, u32, [*]?*anyopaque, ?*u32) callconv(cc) HRESULT,
    Skip: *const fn (*anyopaque, u32) callconv(cc) HRESULT,
    Reset: *const fn (*anyopaque) callconv(cc) HRESULT,
    Clone: *const fn (*anyopaque, *?*anyopaque) callconv(cc) HRESULT,
};

// An enumerator of COM pointers (monikers or unknowns), each held
const PtrEnum = struct {
    vtbl: *const EnumVtbl = &ptr_enum_vtbl,
    refs: u32 = 1,
    iid: GUID,
    items: []*anyopaque,
    at: usize = 0,

    fn of(p: *anyopaque) *PtrEnum {
        return @ptrCast(@alignCast(p));
    }
};

const ptr_enum_vtbl: EnumVtbl = .{
    .QueryInterface = peQuery,
    .AddRef = peAddRef,
    .Release = peRelease,
    .Next = peNext,
    .Skip = peSkip,
    .Reset = peReset,
    .Clone = peClone,
};

fn newPtrEnum(iid: GUID, items: []const *anyopaque, at: usize) ?*PtrEnum {
    const e = a.create(PtrEnum) catch return null;
    const copy = a.dupe(*anyopaque, items) catch {
        a.destroy(e);
        return null;
    };
    for (copy) |p| _ = b.addRef(p);
    e.* = .{ .iid = iid, .items = copy, .at = at };
    return e;
}

fn peQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, PtrEnum.of(p).iid)) {
        _ = peAddRef(p);
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn peAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&PtrEnum.of(p).refs);
}

fn peRelease(p: *anyopaque) callconv(cc) u32 {
    const e = PtrEnum.of(p);
    const n = b.decr(&e.refs);
    if (n == 0) {
        for (e.items) |x| _ = b.release(x);
        a.free(e.items);
        a.destroy(e);
    }
    return n;
}

fn peNext(p: *anyopaque, n: u32, out: [*]?*anyopaque, got: ?*u32) callconv(cc) HRESULT {
    const e = PtrEnum.of(p);
    var k: u32 = 0;
    while (k < n and e.at < e.items.len) : (k += 1) {
        out[k] = e.items[e.at];
        _ = b.addRef(e.items[e.at]);
        e.at += 1;
    }
    if (got) |g| g.* = k;
    return if (k == n) b.S_OK else b.S_FALSE;
}

fn peSkip(p: *anyopaque, n: u32) callconv(cc) HRESULT {
    const e = PtrEnum.of(p);
    e.at = @min(e.at + n, e.items.len);
    return if (e.at < e.items.len) b.S_OK else b.S_FALSE;
}

fn peReset(p: *anyopaque) callconv(cc) HRESULT {
    PtrEnum.of(p).at = 0;
    return b.S_OK;
}

fn peClone(p: *anyopaque, out: *?*anyopaque) callconv(cc) HRESULT {
    const e = PtrEnum.of(p);
    out.* = newPtrEnum(e.iid, e.items, e.at) orelse return b.E_OUTOFMEMORY;
    return b.S_OK;
}

fn rotEnum(_: *anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    lock.lock();
    defer lock.unlock();
    var mks: std.ArrayListUnmanaged(*anyopaque) = .empty;
    defer mks.deinit(a);
    for (running.items) |r| mks.append(a, r.mk) catch return b.E_OUTOFMEMORY;
    o.* = newPtrEnum(b.IID_IEnumMoniker, mks.items, 0) orelse return b.E_OUTOFMEMORY;
    return b.S_OK;
}

pub fn GetRunningObjectTable(_: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = &rot;
    return b.S_OK;
}

// BIND CONTEXTS: the objects bound through them, named parameters,
// the options

const BIND_OPTS = extern struct { cbStruct: u32, grfFlags: u32, grfMode: u32, dwTickCountDeadline: u32 };

const BindVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    RegisterObjectBound: *const fn (*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    RevokeObjectBound: *const fn (*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    ReleaseBoundObjects: *const fn (*anyopaque) callconv(cc) HRESULT,
    SetBindOptions: *const fn (*anyopaque, ?*const BIND_OPTS) callconv(cc) HRESULT,
    GetBindOptions: *const fn (*anyopaque, ?*BIND_OPTS) callconv(cc) HRESULT,
    GetRunningObjectTable: *const fn (*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    RegisterObjectParam: *const fn (*anyopaque, ?[*:0]const u16, ?*anyopaque) callconv(cc) HRESULT,
    GetObjectParam: *const fn (*anyopaque, ?[*:0]const u16, ?*?*anyopaque) callconv(cc) HRESULT,
    EnumObjectParam: *const fn (*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    RevokeObjectParam: *const fn (*anyopaque, ?[*:0]const u16) callconv(cc) HRESULT,
};

const Param = struct { name: []u16, obj: *anyopaque };

const Bind = struct {
    vtbl: *const BindVtbl = &bind_vtbl,
    refs: u32 = 1,
    opts: BIND_OPTS = .{ .cbStruct = @sizeOf(BIND_OPTS), .grfFlags = 0, .grfMode = 0x12, .dwTickCountDeadline = 0 },
    bound: std.ArrayListUnmanaged(*anyopaque) = .empty,
    params: std.ArrayListUnmanaged(Param) = .empty,

    fn of(p: *anyopaque) *Bind {
        return @ptrCast(@alignCast(p));
    }
};

const bind_vtbl: BindVtbl = .{
    .QueryInterface = bcQuery,
    .AddRef = bcAddRef,
    .Release = bcRelease,
    .RegisterObjectBound = bcBound,
    .RevokeObjectBound = bcUnbound,
    .ReleaseBoundObjects = bcReleaseBound,
    .SetBindOptions = bcSetOpts,
    .GetBindOptions = bcGetOpts,
    .GetRunningObjectTable = bcRot,
    .RegisterObjectParam = bcSetParam,
    .GetObjectParam = bcGetParam,
    .EnumObjectParam = bcEnumParam,
    .RevokeObjectParam = bcRevokeParam,
};

fn bcQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, b.IID_IBindCtx)) {
        _ = bcAddRef(p);
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn bcAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&Bind.of(p).refs);
}

fn bcRelease(p: *anyopaque) callconv(cc) u32 {
    const s = Bind.of(p);
    const n = b.decr(&s.refs);
    if (n == 0) {
        _ = bcReleaseBound(p);
        s.bound.deinit(a);
        for (s.params.items) |x| {
            _ = b.release(x.obj);
            a.free(x.name);
        }
        s.params.deinit(a);
        a.destroy(s);
    }
    return n;
}

fn bcBound(p: *anyopaque, obj: ?*anyopaque) callconv(cc) HRESULT {
    const o = obj orelse return b.E_INVALIDARG;
    Bind.of(p).bound.append(a, o) catch return b.E_OUTOFMEMORY;
    _ = b.addRef(o);
    return b.S_OK;
}

fn bcUnbound(p: *anyopaque, obj: ?*anyopaque) callconv(cc) HRESULT {
    const s = Bind.of(p);
    for (s.bound.items, 0..) |x, i| if (x == obj) {
        _ = s.bound.orderedRemove(i);
        _ = b.release(x);
        return b.S_OK;
    };
    return MK_E_NOOBJECT;
}

fn bcReleaseBound(p: *anyopaque) callconv(cc) HRESULT {
    const s = Bind.of(p);
    for (s.bound.items) |x| _ = b.release(x);
    s.bound.clearRetainingCapacity();
    return b.S_OK;
}

fn bcSetOpts(p: *anyopaque, o: ?*const BIND_OPTS) callconv(cc) HRESULT {
    const x = o orelse return b.E_INVALIDARG;
    const s = Bind.of(p);
    const keep = s.opts.cbStruct;
    s.opts = x.*;
    s.opts.cbStruct = keep;
    return b.S_OK;
}

fn bcGetOpts(p: *anyopaque, o: ?*BIND_OPTS) callconv(cc) HRESULT {
    const x = o orelse return b.E_INVALIDARG;
    const cb = x.cbStruct;
    const s = Bind.of(p);
    // BIND_OPTS2/3 are longer, their extra fields zeroed:
    const bytes: [*]u8 = @ptrCast(x);
    if (cb > @sizeOf(BIND_OPTS)) @memset(bytes[@sizeOf(BIND_OPTS)..cb], 0);
    x.* = s.opts;
    x.cbStruct = cb;
    return b.S_OK;
}

fn bcRot(_: *anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    return GetRunningObjectTable(0, out);
}

fn paramAt(s: *Bind, name: []const u16) ?usize {
    for (s.params.items, 0..) |x, i| if (std.mem.eql(u16, x.name, name)) return i;
    return null;
}

fn bcSetParam(p: *anyopaque, name: ?[*:0]const u16, obj: ?*anyopaque) callconv(cc) HRESULT {
    const s = Bind.of(p);
    const n = std.mem.span(name orelse return b.E_INVALIDARG);
    const o = obj orelse return b.E_INVALIDARG;
    _ = b.addRef(o);
    if (paramAt(s, n)) |i| {
        _ = b.release(s.params.items[i].obj);
        s.params.items[i].obj = o;
        return b.S_OK;
    }
    const copy = a.dupe(u16, n) catch {
        _ = b.release(o);
        return b.E_OUTOFMEMORY;
    };
    s.params.append(a, .{ .name = copy, .obj = o }) catch {
        a.free(copy);
        _ = b.release(o);
        return b.E_OUTOFMEMORY;
    };
    return b.S_OK;
}

fn bcGetParam(p: *anyopaque, name: ?[*:0]const u16, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    const s = Bind.of(p);
    const i = paramAt(s, std.mem.span(name orelse return b.E_INVALIDARG)) orelse return b.E_FAIL;
    o.* = s.params.items[i].obj;
    _ = b.addRef(s.params.items[i].obj);
    return b.S_OK;
}

fn bcEnumParam(_: *anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return b.E_NOTIMPL;
}

fn bcRevokeParam(p: *anyopaque, name: ?[*:0]const u16) callconv(cc) HRESULT {
    const s = Bind.of(p);
    const i = paramAt(s, std.mem.span(name orelse return b.E_INVALIDARG)) orelse return b.S_FALSE;
    const x = s.params.orderedRemove(i);
    _ = b.release(x.obj);
    a.free(x.name);
    return b.S_OK;
}

pub fn CreateBindCtx(_: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    const s = a.create(Bind) catch return b.E_OUTOFMEMORY;
    s.* = .{};
    o.* = s;
    return b.S_OK;
}

// MONIKERS: a file's path, an item's name (after a delimiter), two
// monikers composed

const MonikerVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    GetClassID: *const fn (*anyopaque, ?*GUID) callconv(cc) HRESULT,
    IsDirty: *const fn (*anyopaque) callconv(cc) HRESULT,
    Load: *const fn (*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    Save: *const fn (*anyopaque, ?*anyopaque, i32) callconv(cc) HRESULT,
    GetSizeMax: *const fn (*anyopaque, ?*u64) callconv(cc) HRESULT,
    BindToObject: *const fn (*anyopaque, ?*anyopaque, ?*anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    BindToStorage: *const fn (*anyopaque, ?*anyopaque, ?*anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    Reduce: *const fn (*anyopaque, ?*anyopaque, u32, ?*?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    ComposeWith: *const fn (*anyopaque, ?*anyopaque, i32, ?*?*anyopaque) callconv(cc) HRESULT,
    Enum: *const fn (*anyopaque, i32, ?*?*anyopaque) callconv(cc) HRESULT,
    IsEqual: *const fn (*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    Hash: *const fn (*anyopaque, ?*u32) callconv(cc) HRESULT,
    IsRunning: *const fn (*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    GetTimeOfLastChange: *const fn (*anyopaque, ?*anyopaque, ?*anyopaque, ?*FILETIME) callconv(cc) HRESULT,
    Inverse: *const fn (*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    CommonPrefixWith: *const fn (*anyopaque, ?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    RelativePathTo: *const fn (*anyopaque, ?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    GetDisplayName: *const fn (*anyopaque, ?*anyopaque, ?*anyopaque, ?*?[*:0]u16) callconv(cc) HRESULT,
    ParseDisplayName: *const fn (*anyopaque, ?*anyopaque, ?*anyopaque, ?[*:0]const u16, ?*u32, ?*?*anyopaque) callconv(cc) HRESULT,
    IsSystemMoniker: *const fn (*anyopaque, ?*u32) callconv(cc) HRESULT,
};

const Kind = enum(u8) { file, item, composite };

// A COM object in Zig's own layout, its vtable checked first
const Moniker = struct {
    vtbl: *const MonikerVtbl = &moniker_vtbl,
    refs: u32 = 1,
    kind: Kind,
    text: []u16 = &.{},
    delim: []u16 = &.{},
    left: ?*anyopaque = null,
    right: ?*anyopaque = null,

    fn of(p: *anyopaque) *Moniker {
        return @ptrCast(@alignCast(p));
    }

    fn ours(p: *anyopaque) ?*Moniker {
        if (@intFromPtr(b.vtbl(p)) != @intFromPtr(&moniker_vtbl)) return null;
        return of(p);
    }
};

const moniker_vtbl: MonikerVtbl = .{
    .QueryInterface = mkQuery,
    .AddRef = mkAddRef,
    .Release = mkRelease,
    .GetClassID = mkClass,
    .IsDirty = mkIsDirty,
    .Load = mkLoad,
    .Save = mkSave,
    .GetSizeMax = mkSizeMax,
    .BindToObject = mkBind,
    .BindToStorage = mkBindStorage,
    .Reduce = mkReduce,
    .ComposeWith = mkCompose,
    .Enum = mkEnum,
    .IsEqual = mkIsEqual,
    .Hash = mkHash,
    .IsRunning = mkIsRunning,
    .GetTimeOfLastChange = mkLastChange,
    .Inverse = mkInverse,
    .CommonPrefixWith = mkPrefix,
    .RelativePathTo = mkRelative,
    .GetDisplayName = mkDisplayName,
    .ParseDisplayName = mkParse,
    .IsSystemMoniker = mkSystem,
};

fn newMoniker(kind: Kind, text: []const u16, delim: []const u16) ?*Moniker {
    const m = a.create(Moniker) catch return null;
    const t = a.dupe(u16, text) catch {
        a.destroy(m);
        return null;
    };
    const d = a.dupe(u16, delim) catch {
        a.free(t);
        a.destroy(m);
        return null;
    };
    m.* = .{ .kind = kind, .text = t, .delim = d };
    return m;
}

fn mkQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, b.IID_IMoniker) or b.eq(id, b.IID_IPersist) or b.eq(id, b.IID_IPersistStream)) {
        _ = mkAddRef(p);
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn mkAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&Moniker.of(p).refs);
}

fn mkRelease(p: *anyopaque) callconv(cc) u32 {
    const m = Moniker.of(p);
    const n = b.decr(&m.refs);
    if (n == 0) {
        if (m.left) |x| _ = b.release(x);
        if (m.right) |x| _ = b.release(x);
        a.free(m.text);
        a.free(m.delim);
        a.destroy(m);
    }
    return n;
}

fn mkClass(p: *anyopaque, out: ?*GUID) callconv(cc) HRESULT {
    const o = out orelse return b.E_POINTER;
    o.* = b.ole(switch (Moniker.of(p).kind) {
        .file => 0x303,
        .item => 0x304,
        .composite => 0x309,
    });
    return b.S_OK;
}

fn mkIsDirty(_: *anyopaque) callconv(cc) HRESULT {
    return b.S_FALSE;
}

// Monikers are kept in memory only (no IPersistStream form)
fn mkLoad(_: *anyopaque, _: ?*anyopaque) callconv(cc) HRESULT {
    return b.E_NOTIMPL;
}

fn mkSave(_: *anyopaque, _: ?*anyopaque, _: i32) callconv(cc) HRESULT {
    return b.E_NOTIMPL;
}

fn mkSizeMax(_: *anyopaque, _: ?*u64) callconv(cc) HRESULT {
    return b.E_NOTIMPL;
}

const IID_IOleItemContainer = b.ole(0x0000011C);

// Running: the table's object; a file: its class's object, loading
// it through IPersistFile; an item: the GetObject of the container
// on its left; a composite: the right part bound with the left
fn mkBind(p: *anyopaque, bc: ?*anyopaque, left: ?*anyopaque, riid: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_POINTER;
    o.* = null;
    const id = (riid orelse return b.E_INVALIDARG).*;
    const m = Moniker.of(p);
    if (m.kind != .item) {
        var obj: ?*anyopaque = null;
        if (rotGetObject(&rot, p, &obj) == b.S_OK) {
            defer _ = b.release(obj.?);
            return b.query(obj.?, id, o);
        }
    }
    switch (m.kind) {
        .file => {
            var path: [261]u16 = undefined;
            const n = @min(m.text.len, 260);
            @memcpy(path[0..n], m.text[0..n]);
            path[n] = 0;
            var clsid: GUID = undefined;
            var r = storage.GetClassFile(@ptrCast(&path), &clsid);
            if (r < 0) return r;
            var pf: ?*anyopaque = null;
            r = @import("../ole.zig").CoCreateInstance(&clsid, null, 1 | 4, &b.IID_IPersistFile, &pf);
            if (r < 0) return r;
            defer _ = b.release(pf.?);
            const load = b.method(*const fn (*anyopaque, ?[*:0]const u16, u32) callconv(cc) HRESULT, pf.?, 5);
            r = load(pf.?, @ptrCast(&path), 0);
            if (r < 0) return r;
            return b.query(pf.?, id, o);
        },
        .item => {
            const l = left orelse return MK_E_SYNTAX;
            const bind = b.method(*const fn (*anyopaque, ?*anyopaque, ?*anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT, l, 8);
            var cont: ?*anyopaque = null;
            var r = bind(l, bc, null, &IID_IOleItemContainer, &cont);
            if (r < 0) return r;
            defer _ = b.release(cont.?);
            var name: [256]u16 = undefined;
            const n = @min(m.text.len, 255);
            @memcpy(name[0..n], m.text[0..n]);
            name[n] = 0;
            const get = b.method(*const fn (*anyopaque, ?[*:0]const u16, u32, ?*anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT, cont.?, 6);
            r = get(cont.?, @ptrCast(&name), 1, bc, &id, o);
            return r;
        },
        .composite => {
            const r_ = m.right.?;
            const bind = b.method(*const fn (*anyopaque, ?*anyopaque, ?*anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT, r_, 8);
            return bind(r_, bc, m.left, &id, o);
        },
    }
}

fn mkBindStorage(p: *anyopaque, bc: ?*anyopaque, left: ?*anyopaque, riid: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const m = Moniker.of(p);
    const id = riid orelse return b.E_INVALIDARG;
    if (m.kind == .file and b.eq(id, b.IID_IStorage)) {
        const o = out orelse return b.E_POINTER;
        var path: [261]u16 = undefined;
        const n = @min(m.text.len, 260);
        @memcpy(path[0..n], m.text[0..n]);
        path[n] = 0;
        return storage.StgOpenStorage(@ptrCast(&path), null, 0x12, null, 0, o);
    }
    return mkBind(p, bc, left, riid, out);
}

fn mkReduce(p: *anyopaque, _: ?*anyopaque, _: u32, _: ?*?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_POINTER;
    _ = mkAddRef(p);
    o.* = p;
    return MK_S_REDUCED_TO_SELF;
}

fn mkCompose(p: *anyopaque, right: ?*anyopaque, only_if_not_generic: i32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_POINTER;
    o.* = null;
    if (only_if_not_generic != 0) return MK_E_NEEDGENERIC;
    return CreateGenericComposite(p, right, o);
}

fn mkEnum(_: *anyopaque, _: i32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_POINTER;
    o.* = null;
    return b.S_OK;
}

fn sameText(x: []const u16, y: []const u16) bool {
    if (x.len != y.len) return false;
    for (x, y) |p, q| if (zdos.win32.upper(p) != zdos.win32.upper(q)) return false;
    return true;
}

fn mkIsEqual(p: *anyopaque, other: ?*anyopaque) callconv(cc) HRESULT {
    const q = other orelse return b.S_FALSE;
    const x = Moniker.of(p);
    const y = Moniker.ours(q) orelse return b.S_FALSE;
    if (x.kind != y.kind) return b.S_FALSE;
    return switch (x.kind) {
        .file, .item => if (sameText(x.text, y.text)) b.S_OK else b.S_FALSE,
        .composite => if (same(x.left.?, y.left.?) and same(x.right.?, y.right.?)) b.S_OK else b.S_FALSE,
    };
}

fn mkHash(p: *anyopaque, out: ?*u32) callconv(cc) HRESULT {
    const o = out orelse return b.E_POINTER;
    const m = Moniker.of(p);
    var h: u32 = @intFromEnum(m.kind);
    for (m.text) |c| h = h *% 31 +% zdos.win32.upper(c);
    if (m.kind == .composite) {
        var l: u32 = 0;
        var r: u32 = 0;
        const hash = b.method(*const fn (*anyopaque, ?*u32) callconv(cc) HRESULT, m.left.?, 14);
        _ = hash(m.left.?, &l);
        _ = b.method(*const fn (*anyopaque, ?*u32) callconv(cc) HRESULT, m.right.?, 14)(m.right.?, &r);
        h ^= l *% 7 +% r;
    }
    o.* = h;
    return b.S_OK;
}

fn mkIsRunning(p: *anyopaque, _: ?*anyopaque, _: ?*anyopaque, newly: ?*anyopaque) callconv(cc) HRESULT {
    if (newly) |n| if (same(p, n)) return b.S_OK;
    return rotIsRunning(&rot, p);
}

fn mkLastChange(p: *anyopaque, _: ?*anyopaque, _: ?*anyopaque, out: ?*FILETIME) callconv(cc) HRESULT {
    return rotLastChange(&rot, p, out);
}

fn mkInverse(_: *anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return MK_E_NOINVERSE;
}

fn mkPrefix(p: *anyopaque, other: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_POINTER;
    o.* = null;
    if (mkIsEqual(p, other) == b.S_OK) {
        _ = mkAddRef(p);
        o.* = p;
        return MK_S_US;
    }
    return MK_E_NOPREFIX;
}

fn mkRelative(_: *anyopaque, _: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return b.E_NOTIMPL;
}

fn displayInto(p: *anyopaque, out: *std.ArrayListUnmanaged(u16)) HRESULT {
    var s: ?[*:0]u16 = null;
    const get = b.method(*const fn (*anyopaque, ?*anyopaque, ?*anyopaque, ?*?[*:0]u16) callconv(cc) HRESULT, p, 20);
    const r = get(p, null, null, &s);
    if (r < 0) return r;
    defer b.free(s);
    out.appendSlice(a, std.mem.span(s.?)) catch return b.E_OUTOFMEMORY;
    return b.S_OK;
}

fn mkDisplayName(p: *anyopaque, _: ?*anyopaque, _: ?*anyopaque, out: ?*?[*:0]u16) callconv(cc) HRESULT {
    const o = out orelse return b.E_POINTER;
    const m = Moniker.of(p);
    var s: std.ArrayListUnmanaged(u16) = .empty;
    defer s.deinit(a);
    switch (m.kind) {
        .file => s.appendSlice(a, m.text) catch return b.E_OUTOFMEMORY,
        .item => {
            s.appendSlice(a, m.delim) catch return b.E_OUTOFMEMORY;
            s.appendSlice(a, m.text) catch return b.E_OUTOFMEMORY;
        },
        .composite => {
            var r = displayInto(m.left.?, &s);
            if (r < 0) return r;
            r = displayInto(m.right.?, &s);
            if (r < 0) return r;
        },
    }
    o.* = b.dupWide(s.items) orelse return b.E_OUTOFMEMORY;
    return b.S_OK;
}

fn mkParse(_: *anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?[*:0]const u16, eaten: ?*u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (eaten) |e| e.* = 0;
    if (out) |o| o.* = null;
    return MK_E_SYNTAX;
}

fn mkSystem(p: *anyopaque, out: ?*u32) callconv(cc) HRESULT {
    const o = out orelse return b.E_POINTER;
    o.* = switch (Moniker.of(p).kind) {
        .file => 2,
        .item => 4,
        .composite => 1,
    };
    return b.S_OK;
}

pub fn CreateFileMoniker(path: ?[*:0]const u16, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    const s = std.mem.span(path orelse return MK_E_SYNTAX);
    o.* = newMoniker(.file, s, &.{}) orelse return b.E_OUTOFMEMORY;
    return b.S_OK;
}

pub fn CreateItemMoniker(delim: ?[*:0]const u16, item: ?[*:0]const u16, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    const d = if (delim) |x| std.mem.span(x) else &[_]u16{};
    const s = std.mem.span(item orelse return MK_E_SYNTAX);
    o.* = newMoniker(.item, s, d) orelse return b.E_OUTOFMEMORY;
    return b.S_OK;
}

pub fn CreateGenericComposite(first: ?*anyopaque, rest: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    if (first == null and rest == null) return b.E_INVALIDARG;
    if (first == null or rest == null) {
        const one = (first orelse rest).?;
        _ = b.addRef(one);
        o.* = one;
        return b.S_OK;
    }
    const m = newMoniker(.composite, &.{}, &.{}) orelse return b.E_OUTOFMEMORY;
    m.left = first;
    m.right = rest;
    _ = b.addRef(first.?);
    _ = b.addRef(rest.?);
    o.* = m;
    return b.S_OK;
}

// "path!item!item": a file moniker, then item monikers ("!" theirs)
pub fn MkParseDisplayName(_: ?*anyopaque, name: ?[*:0]const u16, eaten: ?*u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    if (eaten) |e| e.* = 0;
    const s = std.mem.span(name orelse return MK_E_SYNTAX);
    if (s.len == 0) return MK_E_SYNTAX;
    const end = std.mem.indexOfScalar(u16, s, '!') orelse s.len;
    if (end == 0) return MK_E_SYNTAX;
    var mk: *anyopaque = newMoniker(.file, s[0..end], &.{}) orelse return b.E_OUTOFMEMORY;
    var at = end;
    const bang = [_]u16{'!'};
    while (at < s.len) {
        const from = at + 1;
        const stop = if (std.mem.indexOfScalarPos(u16, s, from, '!')) |x| x else s.len;
        const item = newMoniker(.item, s[from..stop], &bang) orelse {
            _ = b.release(mk);
            return b.E_OUTOFMEMORY;
        };
        var c: ?*anyopaque = null;
        const r = CreateGenericComposite(mk, item, &c);
        _ = b.release(mk);
        _ = b.release(item);
        if (r < 0) return r;
        mk = c.?;
        at = stop;
    }
    if (eaten) |e| e.* = @intCast(s.len);
    o.* = mk;
    return b.S_OK;
}

// A display name bound (MkParseDisplayName, BindToObject)
pub fn CoGetObject(name: ?[*:0]const u16, _: ?*anyopaque, riid: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    var bc: ?*anyopaque = null;
    var r = CreateBindCtx(0, &bc);
    if (r < 0) return r;
    defer _ = b.release(bc.?);
    var mk: ?*anyopaque = null;
    var eaten: u32 = 0;
    r = MkParseDisplayName(bc, name, &eaten, &mk);
    if (r < 0) return r;
    defer _ = b.release(mk.?);
    return mkBind(mk.?, bc, null, riid, o);
}

// MARSHALING IN ONE PROCESS: "MEOW", the flags, the interface, the
// process, the pointer (held: one reference per marshal)

const Packet = extern struct {
    sig: u32 = 0x574F454D,
    flags: u32,
    iid: GUID,
    process: u32,
    pad: u32 = 0,
    ptr: u64,
};
const MSHLFLAGS_NORMAL = 0;

fn process() u32 {
    return if (b.K()) |k| k.GetCurrentProcessId() else 0;
}

pub fn CoGetMarshalSizeMax(size: ?*u32, _: ?*const GUID, _: ?*anyopaque, _: u32, _: ?*anyopaque, _: u32) callconv(cc) HRESULT {
    const s = size orelse return b.E_INVALIDARG;
    s.* = @sizeOf(Packet);
    return b.S_OK;
}

pub fn CoMarshalInterface(stm: ?*anyopaque, riid: ?*const GUID, obj: ?*anyopaque, _: u32, _: ?*anyopaque, flags: u32) callconv(cc) HRESULT {
    const s = stm orelse return b.E_INVALIDARG;
    const id = riid orelse return b.E_INVALIDARG;
    const o = obj orelse return b.E_INVALIDARG;
    var itf: ?*anyopaque = null;
    var r = b.query(o, id.*, &itf);
    if (r < 0) return r;
    const pk = Packet{ .flags = flags, .iid = id.*, .process = process(), .ptr = @intFromPtr(itf.?) };
    const wr = b.method(*const fn (*anyopaque, ?*const anyopaque, u32, ?*u32) callconv(cc) HRESULT, s, 4);
    var put: u32 = 0;
    r = wr(s, &pk, @sizeOf(Packet), &put);
    if (r < 0 or put != @sizeOf(Packet)) {
        _ = b.release(itf.?);
        return if (r < 0) r else streams.STG_E_MEDIUMFULL;
    }
    return b.S_OK;
}

fn readPacket(s: *anyopaque, pk: *Packet) HRESULT {
    const rd = b.method(*const fn (*anyopaque, ?*anyopaque, u32, ?*u32) callconv(cc) HRESULT, s, 3);
    var got: u32 = 0;
    const r = rd(s, pk, @sizeOf(Packet), &got);
    if (r < 0) return r;
    if (got != @sizeOf(Packet) or pk.sig != 0x574F454D or pk.process != process() or pk.ptr == 0) return CO_E_MARSHAL_DATA;
    return b.S_OK;
}

pub fn CoUnmarshalInterface(stm: ?*anyopaque, riid: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const s = stm orelse return b.E_INVALIDARG;
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    var pk: Packet = undefined;
    var r = readPacket(s, &pk);
    if (r < 0) return r;
    const p: *anyopaque = @ptrFromInt(@as(usize, @intCast(pk.ptr)));
    const id = if (riid) |x| (if (std.meta.eql(x.*, std.mem.zeroes(GUID))) pk.iid else x.*) else pk.iid;
    r = b.query(p, id, o);
    if (pk.flags == MSHLFLAGS_NORMAL) _ = b.release(p);
    return r;
}

pub fn CoReleaseMarshalData(stm: ?*anyopaque) callconv(cc) HRESULT {
    const s = stm orelse return b.E_INVALIDARG;
    var pk: Packet = undefined;
    const r = readPacket(s, &pk);
    if (r < 0) return r;
    _ = b.release(@ptrFromInt(@as(usize, @intCast(pk.ptr))));
    return b.S_OK;
}

fn rewind(s: *anyopaque) void {
    const seek = b.method(*const fn (*anyopaque, i64, u32, ?*u64) callconv(cc) HRESULT, s, 5);
    _ = seek(s, 0, 0, null);
}

pub fn CoMarshalInterThreadInterfaceInStream(riid: ?*const GUID, obj: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    var s: ?*anyopaque = null;
    var r = streams.CreateStreamOnHGlobal(null, 1, &s);
    if (r < 0) return r;
    r = CoMarshalInterface(s, riid, obj, 0, null, MSHLFLAGS_NORMAL);
    if (r < 0) {
        _ = b.release(s.?);
        return r;
    }
    rewind(s.?);
    o.* = s;
    return b.S_OK;
}

pub fn CoGetInterfaceAndReleaseStream(stm: ?*anyopaque, riid: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const s = stm orelse return b.E_INVALIDARG;
    const r = CoUnmarshalInterface(s, riid, out);
    _ = b.release(s);
    return r;
}

// The Global Interface Table works so too (CLSID_StdGlobalInterfaceTable
// isn't a class here); the object itself is shared

// APARTMENTS' ANSWERS: one apartment, the main one (an STA)

pub fn CoGetApartmentType(kind: ?*i32, qualifier: ?*i32) callconv(cc) HRESULT {
    const k = kind orelse return b.E_INVALIDARG;
    const q = qualifier orelse return b.E_INVALIDARG;
    if (starts() == 0) {
        k.* = -1;
        q.* = 0;
        return CO_E_NOTINITIALIZED;
    }
    k.* = 3; // APTTYPE_MAINSTA
    q.* = 0;
    return b.S_OK;
}

const IID_IComThreadingInfo = b.ole(0x000001CE);
const IID_IContext = b.ole(0x000001C0);

const ContextVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    GetCurrentApartmentType: *const fn (*anyopaque, ?*i32) callconv(cc) HRESULT,
    GetCurrentThreadType: *const fn (*anyopaque, ?*i32) callconv(cc) HRESULT,
    GetCurrentLogicalThreadId: *const fn (*anyopaque, ?*GUID) callconv(cc) HRESULT,
    SetCurrentLogicalThreadId: *const fn (*anyopaque, ?*const GUID) callconv(cc) HRESULT,
};

var context = Static{ .vtbl = &context_vtbl };
var logical_thread: GUID = b.guid(0x5A3D0E11, 0x2D0F, 0x4C2A, .{ 0x9E, 0x10, 0x5A, 0x1D, 0x05, 0x00, 0x00, 0x01 });

const context_vtbl: ContextVtbl = .{
    .QueryInterface = ctxQuery,
    .AddRef = staticRef,
    .Release = staticRef,
    .GetCurrentApartmentType = ctxApartment,
    .GetCurrentThreadType = ctxThread,
    .GetCurrentLogicalThreadId = ctxGetId,
    .SetCurrentLogicalThreadId = ctxSetId,
};

fn ctxQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, IID_IComThreadingInfo) or b.eq(id, b.IID_IAgileObject)) {
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn ctxApartment(_: *anyopaque, out: ?*i32) callconv(cc) HRESULT {
    var q: i32 = 0;
    return CoGetApartmentType(out, &q);
}

fn ctxThread(_: *anyopaque, out: ?*i32) callconv(cc) HRESULT {
    (out orelse return b.E_INVALIDARG).* = 0; // THDTYPE_BLOCKMESSAGES
    return b.S_OK;
}

fn ctxGetId(_: *anyopaque, out: ?*GUID) callconv(cc) HRESULT {
    (out orelse return b.E_INVALIDARG).* = logical_thread;
    return b.S_OK;
}

fn ctxSetId(_: *anyopaque, id: ?*const GUID) callconv(cc) HRESULT {
    logical_thread = (id orelse return b.E_INVALIDARG).*;
    return b.S_OK;
}

pub fn CoGetObjectContext(riid: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    if (starts() == 0) return CO_E_NOTINITIALIZED;
    return ctxQuery(&context, riid orelse return b.E_INVALIDARG, o);
}

pub fn CoGetContextToken(out: ?*usize) callconv(cc) HRESULT {
    const o = out orelse return b.E_POINTER;
    if (starts() == 0) return CO_E_NOTINITIALIZED;
    o.* = @intFromPtr(&context);
    return b.S_OK;
}

// No call comes from another apartment or process
pub fn CoGetCallContext(_: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return RPC_E_CALL_COMPLETE;
}

// No proxies here: every pointer is the object itself
pub fn CoSetProxyBlanket(_: ?*anyopaque, _: u32, _: u32, _: ?[*:0]const u16, _: u32, _: u32, _: ?*anyopaque, _: u32) callconv(cc) HRESULT {
    return b.S_OK;
}

pub fn CoQueryProxyBlanket(_: ?*anyopaque, authn: ?*u32, authz: ?*u32, name: ?*?[*:0]u16, level: ?*u32, imp: ?*u32, ident: ?*?*anyopaque, caps: ?*u32) callconv(cc) HRESULT {
    if (authn) |x| x.* = 0;
    if (authz) |x| x.* = 0;
    if (name) |x| x.* = null;
    if (level) |x| x.* = 1;
    if (imp) |x| x.* = 2;
    if (ident) |x| x.* = null;
    if (caps) |x| x.* = 0;
    return b.S_OK;
}

pub fn CoAllowSetForegroundWindow(_: ?*anyopaque, _: ?*anyopaque) callconv(cc) HRESULT {
    return b.S_OK;
}

pub fn CoFileTimeNow(out: ?*FILETIME) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    const t = now();
    o.* = .{ .dwLowDateTime = @truncate(t), .dwHighDateTime = @truncate(t >> 32) };
    return b.S_OK;
}

// COWAIT_WAITALL 1, COWAIT_ALERTABLE 2; messages are pumped by the
// wait (USER's MsgWaitForMultipleObjectsEx) when USER is there
pub fn CoWaitForMultipleHandles(flags: u32, timeout: u32, count: u32, handles: ?[*]const usize, index: ?*u32) callconv(cc) HRESULT {
    const h = handles orelse return b.E_INVALIDARG;
    const out = index orelse return b.E_INVALIDARG;
    if (count == 0) return b.E_INVALIDARG;
    const k = b.K() orelse return b.E_FAIL;
    const r = k.WaitForMultipleObjectsEx(count, h, @intFromBool(flags & 1 != 0), timeout, @intFromBool(flags & 2 != 0));
    if (r == 0x102) return RPC_S_CALLPENDING; // WAIT_TIMEOUT
    if (r == 0xFFFFFFFF) return b.hr(0x80070000 | (k.GetLastError() & 0xFFFF));
    out.* = if (r >= 0x80 and r < 0x80 + count) r - 0x80 else r;
    return b.S_OK;
}

var mta_users: u32 = 0;

pub fn CoIncrementMTAUsage(cookie: ?*usize) callconv(cc) HRESULT {
    const c = cookie orelse return b.E_INVALIDARG;
    _ = b.incr(&mta_users);
    c.* = @intFromPtr(&mta_users);
    return b.S_OK;
}

pub fn CoDecrementMTAUsage(cookie: usize) callconv(cc) HRESULT {
    if (cookie != @intFromPtr(&mta_users)) return b.E_INVALIDARG;
    _ = b.decr(&mta_users);
    return b.S_OK;
}

// Initialize spies: kept (and held) until revoked, never called
// (COM starts here don't call them)
var spies: std.ArrayListUnmanaged(struct { cookie: u64, spy: *anyopaque }) = .empty;
var spy_cookie: u64 = 1;

pub fn CoRegisterInitializeSpy(spy: ?*anyopaque, cookie: ?*u64) callconv(cc) HRESULT {
    const s = spy orelse return b.E_INVALIDARG;
    const c = cookie orelse return b.E_INVALIDARG;
    var i: ?*anyopaque = null;
    const r = b.query(s, b.ole(0x00000034), &i); // IID_IInitializeSpy
    if (r < 0) return r;
    lock.lock();
    defer lock.unlock();
    spies.append(a, .{ .cookie = spy_cookie, .spy = i.? }) catch {
        _ = b.release(i.?);
        return b.E_OUTOFMEMORY;
    };
    c.* = spy_cookie;
    spy_cookie += 1;
    return b.S_OK;
}

pub fn CoRevokeInitializeSpy(cookie: u64) callconv(cc) HRESULT {
    lock.lock();
    for (spies.items, 0..) |s, i| if (s.cookie == cookie) {
        _ = spies.swapRemove(i);
        lock.unlock();
        _ = b.release(s.spy);
        return b.S_OK;
    };
    lock.unlock();
    return b.E_INVALIDARG;
}

// ERROR INFO: the last one set (per program here, per thread on
// Windows), taken by GetErrorInfo

var error_info: ?*anyopaque = null;

pub fn SetErrorInfo(_: u32, info: ?*anyopaque) callconv(cc) HRESULT {
    if (info) |i| _ = b.addRef(i);
    const old = @atomicRmw(?*anyopaque, &error_info, .Xchg, info, .acq_rel);
    if (old) |o| _ = b.release(o);
    return b.S_OK;
}

pub fn GetErrorInfo(_: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = @atomicRmw(?*anyopaque, &error_info, .Xchg, null, .acq_rel);
    return if (o.* == null) b.S_FALSE else b.S_OK;
}

// ICreateErrorInfo and IErrorInfo in one object (two vtables)

const ErrVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    Guid: *const fn (*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    Source: *const fn (*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    Description: *const fn (*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    HelpFile: *const fn (*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    HelpContext: *const fn (*anyopaque, usize) callconv(cc) HRESULT,
};

const ErrorObj = extern struct {
    info: *const ErrVtbl = &info_vtbl, // IErrorInfo
    create: *const ErrVtbl = &create_vtbl, // ICreateErrorInfo
    refs: u32 = 1,
    guid: GUID = std.mem.zeroes(GUID),
    source: ?[*:0]u16 = null,
    description: ?[*:0]u16 = null,
    help_file: ?[*:0]u16 = null,
    help_context: u32 = 0,

    fn of(p: *anyopaque) *ErrorObj {
        const x: *const *const ErrVtbl = @ptrCast(@alignCast(p));
        const off: usize = if (x.* == &create_vtbl) @offsetOf(ErrorObj, "create") else @offsetOf(ErrorObj, "info");
        const at = @intFromPtr(p) - off;
        return @ptrFromInt(at);
    }
};

const info_vtbl: ErrVtbl = .{
    .QueryInterface = errQuery,
    .AddRef = errAddRef,
    .Release = errRelease,
    .Guid = errGetGuid,
    .Source = errGetSource,
    .Description = errGetDescription,
    .HelpFile = errGetHelpFile,
    .HelpContext = errGetHelpContext,
};

const create_vtbl: ErrVtbl = .{
    .QueryInterface = errQuery,
    .AddRef = errAddRef,
    .Release = errRelease,
    .Guid = errSetGuid,
    .Source = errSetSource,
    .Description = errSetDescription,
    .HelpFile = errSetHelpFile,
    .HelpContext = errSetHelpContext,
};

fn errQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    const e = ErrorObj.of(p);
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, b.IID_IErrorInfo)) {
        out.* = @ptrCast(&e.info);
    } else if (b.eq(id, b.IID_ICreateErrorInfo)) {
        out.* = @ptrCast(&e.create);
    } else {
        out.* = null;
        return b.E_NOINTERFACE;
    }
    _ = b.incr(&e.refs);
    return b.S_OK;
}

fn errAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&ErrorObj.of(p).refs);
}

fn errRelease(p: *anyopaque) callconv(cc) u32 {
    const e = ErrorObj.of(p);
    const n = b.decr(&e.refs);
    if (n == 0) {
        b.free(e.source);
        b.free(e.description);
        b.free(e.help_file);
        a.destroy(e);
    }
    return n;
}

fn setText(field: *?[*:0]u16, v: ?*anyopaque) HRESULT {
    b.free(field.*);
    field.* = null;
    const s: [*:0]const u16 = @ptrCast(@alignCast(v orelse return b.S_OK));
    field.* = b.dupWide(std.mem.span(s)) orelse return b.E_OUTOFMEMORY;
    return b.S_OK;
}

// A BSTR of the text (OLEAUT's layout, ole.zig's maker)
fn getText(field: ?[*:0]u16, out: ?*anyopaque) HRESULT {
    const o: *?[*]u16 = @ptrCast(@alignCast(out orelse return b.E_INVALIDARG));
    o.* = null;
    const s = field orelse return b.S_OK;
    o.* = @import("../ole.zig").bstrOf(std.mem.span(s));
    return b.S_OK;
}

fn errSetGuid(p: *anyopaque, g: ?*anyopaque) callconv(cc) HRESULT {
    ErrorObj.of(p).guid = @as(*const GUID, @ptrCast(@alignCast(g orelse return b.E_INVALIDARG))).*;
    return b.S_OK;
}

fn errSetSource(p: *anyopaque, s: ?*anyopaque) callconv(cc) HRESULT {
    return setText(&ErrorObj.of(p).source, s);
}

fn errSetDescription(p: *anyopaque, s: ?*anyopaque) callconv(cc) HRESULT {
    return setText(&ErrorObj.of(p).description, s);
}

fn errSetHelpFile(p: *anyopaque, s: ?*anyopaque) callconv(cc) HRESULT {
    return setText(&ErrorObj.of(p).help_file, s);
}

fn errSetHelpContext(p: *anyopaque, n: usize) callconv(cc) HRESULT {
    ErrorObj.of(p).help_context = @truncate(n);
    return b.S_OK;
}

fn errGetGuid(p: *anyopaque, out: ?*anyopaque) callconv(cc) HRESULT {
    @as(*GUID, @ptrCast(@alignCast(out orelse return b.E_INVALIDARG))).* = ErrorObj.of(p).guid;
    return b.S_OK;
}

fn errGetSource(p: *anyopaque, out: ?*anyopaque) callconv(cc) HRESULT {
    return getText(ErrorObj.of(p).source, out);
}

fn errGetDescription(p: *anyopaque, out: ?*anyopaque) callconv(cc) HRESULT {
    return getText(ErrorObj.of(p).description, out);
}

fn errGetHelpFile(p: *anyopaque, out: ?*anyopaque) callconv(cc) HRESULT {
    return getText(ErrorObj.of(p).help_file, out);
}

// GetHelpContext's argument is a pointer (DWORD*)
fn errGetHelpContext(p: *anyopaque, out: usize) callconv(cc) HRESULT {
    if (out == 0) return b.E_INVALIDARG;
    @as(*u32, @ptrFromInt(out)).* = ErrorObj.of(p).help_context;
    return b.S_OK;
}

pub fn CreateErrorInfo(out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    const e = a.create(ErrorObj) catch return b.E_OUTOFMEMORY;
    e.* = .{};
    o.* = @ptrCast(&e.create);
    return b.S_OK;
}

// OLE'S RUNNING AND CONTAINMENT: an object's IRunnableObject when it
// has one (GetRunningClass 3, Run 4, IsRunning 5, LockRunning 6,
// SetContainedObject 7), else it counts as running

fn runnable(obj: *anyopaque) ?*anyopaque {
    var r: ?*anyopaque = null;
    if (b.query(obj, b.IID_IRunnableObject, &r) != b.S_OK) return null;
    return r;
}

pub fn OleRun(obj: ?*anyopaque) callconv(cc) HRESULT {
    const o = obj orelse return b.E_INVALIDARG;
    const r = runnable(o) orelse return b.S_OK;
    defer _ = b.release(r);
    return b.method(*const fn (*anyopaque, ?*anyopaque) callconv(cc) HRESULT, r, 4)(r, null);
}

pub fn OleIsRunning(obj: ?*anyopaque) callconv(cc) i32 {
    const o = obj orelse return 0;
    const r = runnable(o) orelse return 1;
    defer _ = b.release(r);
    return b.method(*const fn (*anyopaque) callconv(cc) i32, r, 5)(r);
}

pub fn OleLockRunning(obj: ?*anyopaque, lock_it: i32, last: i32) callconv(cc) HRESULT {
    const o = obj orelse return b.E_INVALIDARG;
    const r = runnable(o) orelse return CoLockObjectExternal(o, lock_it, last);
    defer _ = b.release(r);
    return b.method(*const fn (*anyopaque, i32, i32) callconv(cc) HRESULT, r, 6)(r, lock_it, last);
}

pub fn OleSetContainedObject(obj: ?*anyopaque, contained: i32) callconv(cc) HRESULT {
    const o = obj orelse return b.E_INVALIDARG;
    const r = runnable(o) orelse return b.S_OK;
    defer _ = b.release(r);
    return b.method(*const fn (*anyopaque, i32) callconv(cc) HRESULT, r, 7)(r, contained);
}

// IViewObject::Draw (slot 3) into the rectangle
pub fn OleDraw(obj: ?*anyopaque, aspect: u32, dc: usize, rect: ?*const [4]i32) callconv(cc) HRESULT {
    const o = obj orelse return b.E_INVALIDARG;
    var v: ?*anyopaque = null;
    if (b.query(o, b.IID_IViewObject, &v) != b.S_OK) return OLE_E_BLANK;
    defer _ = b.release(v.?);
    const draw = b.method(*const fn (*anyopaque, u32, i32, ?*anyopaque, ?*anyopaque, usize, usize, ?*const [4]i32, ?*const [4]i32, ?*anyopaque, usize) callconv(cc) HRESULT, v.?, 3);
    return draw(v.?, aspect, -1, null, null, 0, dc, rect, null, null, 0);
}

// SAVING AND LOADING OBJECTS IN STORAGES (IPersistStorage:
// GetClassID 3, IsDirty 4, InitNew 5, Load 6, Save 7, SaveCompleted 8)

pub fn OleSave(obj: ?*anyopaque, stg: ?*anyopaque, same_as_load: i32) callconv(cc) HRESULT {
    const o = obj orelse return b.E_INVALIDARG;
    const s = stg orelse return b.E_INVALIDARG;
    var clsid: GUID = undefined;
    var r = b.method(*const fn (*anyopaque, *GUID) callconv(cc) HRESULT, o, 3)(o, &clsid);
    if (r < 0) return r;
    r = storage.WriteClassStg(s, &clsid);
    if (r < 0) return r;
    return b.method(*const fn (*anyopaque, *anyopaque, i32) callconv(cc) HRESULT, o, 7)(o, s, same_as_load);
}

pub fn OleLoad(stg: ?*anyopaque, riid: ?*const GUID, site: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const s = stg orelse return b.E_INVALIDARG;
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    var clsid: GUID = undefined;
    var r = storage.ReadClassStg(s, &clsid);
    if (r < 0) return r;
    var ps: ?*anyopaque = null;
    r = @import("../ole.zig").CoCreateInstance(&clsid, null, 1 | 4, &b.IID_IPersistStorage, &ps);
    if (r < 0) return r;
    defer _ = b.release(ps.?);
    if (site) |cs| {
        var ob: ?*anyopaque = null;
        if (b.query(ps.?, b.IID_IOleObject, &ob) == b.S_OK) {
            _ = b.method(*const fn (*anyopaque, ?*anyopaque) callconv(cc) HRESULT, ob.?, 3)(ob.?, cs);
            _ = b.release(ob.?);
        }
    }
    r = b.method(*const fn (*anyopaque, *anyopaque) callconv(cc) HRESULT, ps.?, 6)(ps.?, s);
    if (r < 0) return r;
    return b.query(ps.?, (riid orelse &b.IID_IUnknown).*, o);
}

// Embedding and linking objects (OLE's default handlers, compound
// documents' servers) isn't here: no server runs them
pub fn OleCreate(_: ?*const GUID, _: ?*const GUID, _: u32, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return REGDB_E_CLASSNOTREG;
}

pub fn OleCreateFromData(_: ?*anyopaque, _: ?*const GUID, _: u32, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return OLE_E_STATIC;
}

pub fn OleCreateFromFile(_: ?*const GUID, _: ?[*:0]const u16, _: ?*const GUID, _: u32, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return REGDB_E_CLASSNOTREG;
}

pub fn OleCreateLinkToFile(_: ?[*:0]const u16, _: ?*const GUID, _: u32, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return REGDB_E_CLASSNOTREG;
}

pub fn OleCreateStaticFromData(_: ?*anyopaque, _: ?*const GUID, _: u32, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return OLE_E_STATIC;
}

pub fn OleCreateDefaultHandler(_: ?*const GUID, _: ?*anyopaque, _: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return REGDB_E_CLASSNOTREG;
}

// ADVISE HOLDERS: the sinks an object tells of its changes, IAdviseSink
// slots OnDataChange 3, OnViewChange 4, OnRename 5, OnSave 6, OnClose 7

const FORMATETC = extern struct { cfFormat: u16, ptd: ?*anyopaque, dwAspect: u32, lindex: i32, tymed: u32 };
const STGMEDIUM = zdos.ole_api.STGMEDIUM;

const Sink = struct { sink: *anyopaque, conn: u32, fmt: FORMATETC, advf: u32 };

const HolderVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    m3: *const anyopaque,
    m4: *const anyopaque,
    m5: *const anyopaque,
    m6: *const anyopaque,
    m7: *const anyopaque = @ptrCast(&holderNone),
    m8: *const anyopaque = @ptrCast(&holderNone),
};

const Holder = struct {
    vtbl: *const HolderVtbl,
    refs: u32 = 1,
    iid: GUID,
    sinks: std.ArrayListUnmanaged(Sink) = .empty,
    next: u32 = 1,

    fn of(p: *anyopaque) *Holder {
        return @ptrCast(@alignCast(p));
    }

    fn add(h: *Holder, s: Sink) HRESULT {
        h.sinks.append(a, s) catch return b.E_OUTOFMEMORY;
        _ = b.addRef(s.sink);
        return b.S_OK;
    }

    fn remove(h: *Holder, conn: u32) HRESULT {
        for (h.sinks.items, 0..) |s, i| if (s.conn == conn) {
            _ = h.sinks.orderedRemove(i);
            _ = b.release(s.sink);
            return b.S_OK;
        };
        return OLE_E_NOCONNECTION;
    }
};

fn holderNone() callconv(cc) HRESULT {
    return b.E_NOTIMPL;
}

fn hoQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, Holder.of(p).iid)) {
        _ = hoAddRef(p);
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn hoAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&Holder.of(p).refs);
}

fn hoRelease(p: *anyopaque) callconv(cc) u32 {
    const h = Holder.of(p);
    const n = b.decr(&h.refs);
    if (n == 0) {
        for (h.sinks.items) |s| _ = b.release(s.sink);
        h.sinks.deinit(a);
        a.destroy(h);
    }
    return n;
}

fn hoUnadvise(p: *anyopaque, conn: u32) callconv(cc) HRESULT {
    return Holder.of(p).remove(conn);
}

fn hoEnum(_: *anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return b.E_NOTIMPL;
}

// IDataAdviseHolder: Advise 3, Unadvise 4, EnumAdvise 5, SendOnDataChange 6
const ADVF_NODATA = 1;
const ADVF_PRIMEFIRST = 2;
const ADVF_ONLYONCE = 4;

fn daAdvise(p: *anyopaque, data: ?*anyopaque, fmt: ?*const FORMATETC, advf: u32, sink: ?*anyopaque, conn: ?*u32) callconv(cc) HRESULT {
    const h = Holder.of(p);
    const s = sink orelse return b.E_INVALIDARG;
    const f = fmt orelse return b.E_INVALIDARG;
    const c = conn orelse return b.E_INVALIDARG;
    const n = h.next;
    const r = h.add(.{ .sink = s, .conn = n, .fmt = f.*, .advf = advf });
    if (r < 0) return r;
    h.next += 1;
    c.* = n;
    if (advf & ADVF_PRIMEFIRST != 0) if (data) |d| tell(h, h.sinks.items.len - 1, d);
    return b.S_OK;
}

// One sink told of the data (its format got unless ADVF_NODATA)
fn tell(h: *Holder, i: usize, data: *anyopaque) void {
    const s = h.sinks.items[i];
    var m: STGMEDIUM = .{ .tymed = 0, .data = 0, .pUnkForRelease = null };
    var got = false;
    if (s.advf & ADVF_NODATA == 0) {
        const get = b.method(*const fn (*anyopaque, *const FORMATETC, *STGMEDIUM) callconv(cc) HRESULT, data, 3);
        got = get(data, &s.fmt, &m) == b.S_OK;
    }
    b.method(*const fn (*anyopaque, *const FORMATETC, *STGMEDIUM) callconv(cc) void, s.sink, 3)(s.sink, &s.fmt, &m);
    if (got) @import("../ole.zig").ReleaseStgMedium(&m);
}

fn daSend(p: *anyopaque, data: ?*anyopaque, _: u32, _: u32) callconv(cc) HRESULT {
    const h = Holder.of(p);
    const d = data orelse return b.E_INVALIDARG;
    var i: usize = 0;
    while (i < h.sinks.items.len) {
        tell(h, i, d);
        if (h.sinks.items[i].advf & ADVF_ONLYONCE != 0) {
            _ = h.remove(h.sinks.items[i].conn);
        } else i += 1;
    }
    return b.S_OK;
}

const data_holder_vtbl: HolderVtbl = .{
    .QueryInterface = hoQuery,
    .AddRef = hoAddRef,
    .Release = hoRelease,
    .m3 = @ptrCast(&daAdvise),
    .m4 = @ptrCast(&hoUnadvise),
    .m5 = @ptrCast(&hoEnum),
    .m6 = @ptrCast(&daSend),
};

// IOleAdviseHolder: Advise 3, Unadvise 4, EnumAdvise 5,
// SendOnRename 6, SendOnSave 7, SendOnClose 8
fn oaAdvise(p: *anyopaque, sink: ?*anyopaque, conn: ?*u32) callconv(cc) HRESULT {
    const h = Holder.of(p);
    const s = sink orelse return b.E_INVALIDARG;
    const c = conn orelse return b.E_INVALIDARG;
    const n = h.next;
    const r = h.add(.{ .sink = s, .conn = n, .fmt = std.mem.zeroes(FORMATETC), .advf = 0 });
    if (r < 0) return r;
    h.next += 1;
    c.* = n;
    return b.S_OK;
}

fn oaRename(p: *anyopaque, mk: ?*anyopaque) callconv(cc) HRESULT {
    for (Holder.of(p).sinks.items) |s| b.method(*const fn (*anyopaque, ?*anyopaque) callconv(cc) void, s.sink, 5)(s.sink, mk);
    return b.S_OK;
}

fn oaSave(p: *anyopaque) callconv(cc) HRESULT {
    for (Holder.of(p).sinks.items) |s| b.method(*const fn (*anyopaque) callconv(cc) void, s.sink, 6)(s.sink);
    return b.S_OK;
}

fn oaClose(p: *anyopaque) callconv(cc) HRESULT {
    for (Holder.of(p).sinks.items) |s| b.method(*const fn (*anyopaque) callconv(cc) void, s.sink, 7)(s.sink);
    return b.S_OK;
}

const ole_holder_vtbl: HolderVtbl = .{
    .QueryInterface = hoQuery,
    .AddRef = hoAddRef,
    .Release = hoRelease,
    .m3 = @ptrCast(&oaAdvise),
    .m4 = @ptrCast(&hoUnadvise),
    .m5 = @ptrCast(&hoEnum),
    .m6 = @ptrCast(&oaRename),
    .m7 = @ptrCast(&oaSave),
    .m8 = @ptrCast(&oaClose),
};

fn newHolder(vt: *const HolderVtbl, iid: GUID, out: ?*?*anyopaque) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    const h = a.create(Holder) catch return b.E_OUTOFMEMORY;
    h.* = .{ .vtbl = vt, .iid = iid };
    o.* = h;
    return b.S_OK;
}

pub fn CreateDataAdviseHolder(out: ?*?*anyopaque) callconv(cc) HRESULT {
    return newHolder(&data_holder_vtbl, b.IID_IDataAdviseHolder, out);
}

pub fn CreateOleAdviseHolder(out: ?*?*anyopaque) callconv(cc) HRESULT {
    return newHolder(&ole_holder_vtbl, b.IID_IOleAdviseHolder, out);
}

// THE REGISTRY'S OLE ENTRIES (HKEY_CLASSES_ROOT\CLSID\{...}\...)

fn clsidValue(g: *const GUID, tail: []const u8, value: ?[*:0]const u16, out: []u16) ?usize {
    var kb: [120]u8 = undefined;
    return b.classesText(clsidKey(g, tail, &kb), value, out);
}

// USERCLASSTYPE_FULL 1, SHORT 2, APPNAME 3: AuxUserType\<n>, else the
// class's own name
pub fn OleRegGetUserType(clsid: ?*const GUID, form: u32, out: ?*?[*:0]u16) callconv(cc) HRESULT {
    const g = clsid orelse return b.E_INVALIDARG;
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    var v: [260]u16 = undefined;
    var tail: [32]u8 = undefined;
    const t = std.fmt.bufPrint(&tail, "\\AuxUserType\\{d}", .{form}) catch "";
    const n = (if (form != 1) clsidValue(g, t, null, &v) else null) orelse
        clsidValue(g, "", null, &v) orelse return REGDB_E_CLASSNOTREG;
    o.* = b.dupWide(v[0..n]) orelse return b.E_OUTOFMEMORY;
    return b.S_OK;
}

pub fn OleRegGetMiscStatus(clsid: ?*const GUID, aspect: u32, out: ?*u32) callconv(cc) HRESULT {
    const g = clsid orelse return b.E_INVALIDARG;
    const o = out orelse return b.E_INVALIDARG;
    o.* = 0;
    var v: [64]u16 = undefined;
    if (clsidValue(g, "", null, &v) == null) {
        // no default value: still a class if it has a server subkey:
        if (clsidValue(g, "\\InprocServer32", null, &v) == null and clsidValue(g, "\\LocalServer32", null, &v) == null) return REGDB_E_CLASSNOTREG;
    }
    var tail: [32]u8 = undefined;
    const t = std.fmt.bufPrint(&tail, "\\MiscStatus\\{d}", .{aspect}) catch "";
    const n = clsidValue(g, t, null, &v) orelse clsidValue(g, "\\MiscStatus", null, &v) orelse return b.S_OK;
    var x: u32 = 0;
    for (v[0..n]) |c| {
        if (c < '0' or c > '9') break;
        x = x *% 10 +% (c - '0');
    }
    o.* = x;
    return b.S_OK;
}

// OLEVERB: the verb's number, its text, menu flags, attributes;
// HKEY_CLASSES_ROOT\CLSID\{...}\Verb\<n> = "text,flags,attributes"
const OLEVERB = extern struct { lVerb: i32, lpszVerbName: ?[*:0]u16, fuFlags: u32, grfAttribs: u32 };
const Verb = struct { n: i32, text: [64]u16, len: usize, flags: u32, attribs: u32 };

const VerbEnumVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    Next: *const fn (*anyopaque, u32, [*]OLEVERB, ?*u32) callconv(cc) HRESULT,
    Skip: *const fn (*anyopaque, u32) callconv(cc) HRESULT,
    Reset: *const fn (*anyopaque) callconv(cc) HRESULT,
    Clone: *const fn (*anyopaque, *?*anyopaque) callconv(cc) HRESULT,
};

const VerbEnum = struct {
    vtbl: *const VerbEnumVtbl = &verb_enum_vtbl,
    refs: u32 = 1,
    verbs: []Verb,
    at: usize = 0,

    fn of(p: *anyopaque) *VerbEnum {
        return @ptrCast(@alignCast(p));
    }
};

const verb_enum_vtbl: VerbEnumVtbl = .{
    .QueryInterface = veQuery,
    .AddRef = veAddRef,
    .Release = veRelease,
    .Next = veNext,
    .Skip = veSkip,
    .Reset = veReset,
    .Clone = veClone,
};

fn veQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, b.ole(0x00000104))) {
        _ = veAddRef(p);
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn veAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&VerbEnum.of(p).refs);
}

fn veRelease(p: *anyopaque) callconv(cc) u32 {
    const e = VerbEnum.of(p);
    const n = b.decr(&e.refs);
    if (n == 0) {
        a.free(e.verbs);
        a.destroy(e);
    }
    return n;
}

fn veNext(p: *anyopaque, n: u32, out: [*]OLEVERB, got: ?*u32) callconv(cc) HRESULT {
    const e = VerbEnum.of(p);
    var k: u32 = 0;
    while (k < n and e.at < e.verbs.len) : (k += 1) {
        const v = &e.verbs[e.at];
        out[k] = .{ .lVerb = v.n, .lpszVerbName = b.dupWide(v.text[0..v.len]), .fuFlags = v.flags, .grfAttribs = v.attribs };
        e.at += 1;
    }
    if (got) |g| g.* = k;
    return if (k == n) b.S_OK else b.S_FALSE;
}

fn veSkip(p: *anyopaque, n: u32) callconv(cc) HRESULT {
    const e = VerbEnum.of(p);
    e.at = @min(e.at + n, e.verbs.len);
    return if (e.at < e.verbs.len) b.S_OK else b.S_FALSE;
}

fn veReset(p: *anyopaque) callconv(cc) HRESULT {
    VerbEnum.of(p).at = 0;
    return b.S_OK;
}

fn veClone(p: *anyopaque, out: *?*anyopaque) callconv(cc) HRESULT {
    const e = VerbEnum.of(p);
    const c = a.create(VerbEnum) catch return b.E_OUTOFMEMORY;
    const v = a.dupe(Verb, e.verbs) catch {
        a.destroy(c);
        return b.E_OUTOFMEMORY;
    };
    c.* = .{ .verbs = v, .at = e.at };
    out.* = c;
    return b.S_OK;
}

fn lessVerb(_: void, x: Verb, y: Verb) bool {
    return x.n < y.n;
}

fn number(s: []const u16) ?i64 {
    var x: i64 = 0;
    var neg = false;
    var i: usize = 0;
    if (s.len > 0 and s[0] == '-') {
        neg = true;
        i = 1;
    }
    if (i >= s.len) return null;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == ' ') continue;
        if (c < '0' or c > '9') return null;
        x = x * 10 + (c - '0');
    }
    return if (neg) -x else x;
}

pub fn OleRegEnumVerbs(clsid: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const g = clsid orelse return b.E_INVALIDARG;
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    const ad = b.A() orelse return OLEOBJ_E_NOVERBS;
    var kb: [120]u8 = undefined;
    const k = clsidKey(g, "\\Verb", &kb);
    var wk: [120]u16 = undefined;
    const kn = zdos.win32.toWide(k, wk[0..119]);
    wk[kn] = 0;
    var h: zdos.advapi_api.HKEY = 0;
    if (ad.RegOpenKeyExW(zdos.advapi_api.HKEY_CLASSES_ROOT, @ptrCast(&wk), 0, 0x20019, &h) != 0) return OLEOBJ_E_NOVERBS;
    defer _ = ad.RegCloseKey(h);
    var verbs: std.ArrayListUnmanaged(Verb) = .empty;
    defer verbs.deinit(a);
    var i: u32 = 0;
    while (i < 64) : (i += 1) {
        var name: [16]u16 = undefined;
        var nlen: u32 = name.len;
        if (ad.RegEnumKeyExW(h, i, &name, &nlen, null, null, null, null) != 0) break;
        name[@min(nlen, 15)] = 0;
        var val: [128]u16 = undefined;
        var size: u32 = val.len * 2;
        var sub: zdos.advapi_api.HKEY = 0;
        if (ad.RegOpenKeyExW(h, @ptrCast(&name), 0, 0x20019, &sub) != 0) continue;
        const qr = ad.RegQueryValueExW(sub, null, null, null, @ptrCast(&val), &size);
        _ = ad.RegCloseKey(sub);
        if (qr != 0) continue;
        const vn = std.mem.indexOfScalar(u16, val[0 .. size / 2], 0) orelse size / 2;
        var v: Verb = .{ .n = @intCast(number(name[0..nlen]) orelse continue), .text = undefined, .len = 0, .flags = 0, .attribs = 0 };
        var parts = std.mem.splitScalar(u16, val[0..vn], ',');
        const text = parts.next() orelse val[0..0];
        v.len = @min(text.len, 63);
        @memcpy(v.text[0..v.len], text[0..v.len]);
        if (parts.next()) |f| v.flags = @intCast(@max(number(f) orelse 0, 0));
        if (parts.next()) |x| v.attribs = @intCast(@max(number(x) orelse 0, 0));
        verbs.append(a, v) catch return b.E_OUTOFMEMORY;
    }
    if (verbs.items.len == 0) return OLEOBJ_E_NOVERBS;
    std.mem.sort(Verb, verbs.items, {}, lessVerb);
    const e = a.create(VerbEnum) catch return b.E_OUTOFMEMORY;
    e.* = .{ .verbs = verbs.toOwnedSlice(a) catch {
        a.destroy(e);
        return b.E_OUTOFMEMORY;
    } };
    o.* = e;
    return b.S_OK;
}

// A class's icon as a METAFILEPICT: no icons of classes here
pub fn OleGetIconOfClass(_: ?*const GUID, _: ?[*:0]const u16, _: i32) callconv(cc) usize {
    return 0;
}

// MENU DESCRIPTORS (in-place activation's shared menus): the combined
// menu and its group widths, kept
pub fn OleCreateMenuDescriptor(menu: usize, widths: ?*const [6]i32) callconv(cc) usize {
    const p: *[8]usize = @ptrCast(@alignCast(b.alloc(8 * @sizeOf(usize)) orelse return 0));
    p[0] = menu;
    if (widths) |w| for (w, 0..) |x, i| {
        p[1 + i] = @bitCast(@as(isize, x));
    };
    return @intFromPtr(p);
}

pub fn OleDestroyMenuDescriptor(h: usize) callconv(cc) HRESULT {
    if (h != 0) b.free(@ptrFromInt(h));
    return b.S_OK;
}

pub fn OleSetMenuDescriptor(_: usize, _: usize, _: usize, _: ?*anyopaque, _: ?*anyopaque) callconv(cc) HRESULT {
    return b.S_OK;
}

// ACCELERATORS: a key message against a table (USER's ACCEL entries)

const MSG = zdos.win32.MSG;
const ACCEL = zdos.win32.ACCEL;
const FVIRTKEY = 1;
const FSHIFT = 4;
const FCONTROL = 8;
const FALT = 0x10;

pub fn IsAccelerator(table: usize, count: i32, msg: ?*const MSG, cmd: ?*u16) callconv(cc) i32 {
    const m = msg orelse return 0;
    if (table == 0 or count <= 0) return 0;
    const u = b.U() orelse return 0;
    const virt = m.message == 0x100 or m.message == 0x104;
    const char = m.message == 0x102 or m.message == 0x106;
    if (!virt and !char) return 0;
    var entries: [256]ACCEL = undefined;
    const n = u.CopyAcceleratorTableW(table, &entries, @min(count, 256));
    const down = struct {
        fn f(api: *const zdos.user_api.Api, vk: i32) bool {
            return api.GetKeyState(vk) < 0;
        }
    }.f;
    const shift = down(u, 0x10);
    const ctrl = down(u, 0x11);
    const alt = m.message == 0x104 or m.message == 0x106 or down(u, 0x12);
    for (entries[0..@intCast(@max(n, 0))]) |e| {
        if (e.fVirt & FVIRTKEY != 0) {
            if (!virt or e.key != @as(u16, @truncate(m.wParam))) continue;
            if ((e.fVirt & FSHIFT != 0) != shift or (e.fVirt & FCONTROL != 0) != ctrl or (e.fVirt & FALT != 0) != alt) continue;
        } else {
            if (!char or e.key != @as(u16, @truncate(m.wParam))) continue;
            if ((e.fVirt & FALT != 0) != alt) continue;
        }
        if (cmd) |c| c.* = e.cmd;
        return 1;
    }
    return 0;
}

// OLEINPLACEFRAMEINFO: size, MDI, frame, its accelerators, count;
// IOleInPlaceFrame::TranslateAccelerator is slot 14
const FrameInfo = zdos.ole_api.OLEINPLACEFRAMEINFO;

pub fn OleTranslateAccelerator(frame: ?*anyopaque, info: ?*const FrameInfo, msg: ?*const MSG) callconv(cc) HRESULT {
    const f = frame orelse return b.E_INVALIDARG;
    const i = info orelse return b.E_INVALIDARG;
    var cmd: u16 = 0;
    if (IsAccelerator(i.haccel, @intCast(i.cAccelEntries), msg, &cmd) == 0) return b.S_FALSE;
    return b.method(*const fn (*anyopaque, ?*const MSG, u16) callconv(cc) HRESULT, f, 14)(f, msg, cmd);
}

comptime {
    for (.{ PtrEnum, Bind, Moniker, Holder, VerbEnum }) |T| std.debug.assert(@offsetOf(T, "vtbl") == 0);
}
