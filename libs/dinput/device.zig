// THE DEVICES: IDirectInputDevice 1, 2, 7 and 8 (A and W) for the
// system keyboard and mouse: data formats, cooperative levels,
// acquiring, state, buffered data, properties. USER.ZDL's sink
// feeds them every key and the mouse's own movement.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../dinput.zig");
const objects = @import("objects.zig");
const cc = core.cc;
const a = core.a;
const GUID = core.GUID;
const HR = core.HR;
const P = core.P;
const BOOL = core.BOOL;
const HANDLE = core.HANDLE;
const HWND = core.HWND;
const Iface = core.Iface;
const Kind = objects.Kind;
const Obj = objects.Obj;

const DISCL_EXCLUSIVE = 0x1;
const DISCL_NONEXCLUSIVE = 0x2;
const DISCL_FOREGROUND = 0x4;
const DISCL_BACKGROUND = 0x8;
const DISCL_NOWINKEY = 0x10;
const DIGDD_PEEK = 1;
const DIPH_DEVICE = 0;
const DIPH_BYOFFSET = 1;
const DIPH_BYID = 2;
const DIPH_BYUSAGE = 3;
const DIDC_ATTACHED = 1;
const GA_ROOT = 2;
const unmapped = std.math.maxInt(u32);
const max_buffer = 16384;

const Event = struct { ofs: u32, data: u32, time: u32, seq: u32, app: usize };

pub const Device = struct {
    a: Iface,
    w: Iface,
    refs: u32 = 1,
    kind: ?Kind, // null: till Initialize (a CoCreateInstance one)
    v8: bool,
    version: u32,
    hwnd: HWND = 0,
    level: u32 = DISCL_NONEXCLUSIVE | DISCL_BACKGROUND,
    acquired: bool = false,
    hidden: bool = false, // the pointer, by an exclusive mouse
    // the data format: an object's offset in it, its size
    map: []u32 = &.{},
    size: u32 = 0,
    formatted: bool = false,
    abs: bool = false,
    // the mouse: since the last state (relative), all of it
    delta: [3]i32 = .{ 0, 0, 0 },
    pos: [3]i32 = .{ 0, 0, 0 },
    app: []usize = &.{},
    buf: []Event = &.{},
    head: usize = 0,
    count: usize = 0,
    overflow: bool = false,
    event: HANDLE = 0,
    next: ?*Device = null,
};

// Every device, for the sink
var devices: ?*Device = null;
var sequence: u32 = 0;
// The keyboard and the mouse as the sink saw them
var keys_down = [_]bool{false} ** objects.keyboard.len;
var buttons: u32 = 0;
var sink_on = false;
var mice_acquired: u32 = 0;

fn of(self: *Iface) *Device {
    return @ptrCast(@alignCast(self.owner));
}

fn wide(self: *Iface) bool {
    return self == &of(self).w;
}

pub fn new(kind: ?Kind, v8: bool, version: u32) ?*Device {
    const d = a.create(Device) catch return null;
    d.* = .{ .a = .{ .vtbl = &vtbl, .owner = d }, .w = .{ .vtbl = &vtbl, .owner = d }, .kind = kind, .v8 = v8, .version = version };
    if (kind) |k| if (!setUp(d, k)) {
        a.destroy(d);
        return null;
    };
    return d;
}

// A kind's tables, the device among the sink's
fn setUp(d: *Device, k: Kind) bool {
    const n = objects.list(k).len;
    d.map = a.alloc(u32, n) catch return false;
    d.app = a.alloc(usize, n) catch {
        a.free(d.map);
        d.map = &.{};
        return false;
    };
    @memset(d.map, unmapped);
    @memset(d.app, std.math.maxInt(usize));
    d.kind = k;
    startSink();
    core.lock();
    d.next = devices;
    devices = d;
    core.unlock();
    return true;
}

pub fn drop(d: *Device) void {
    _ = Release(&d.a);
}

pub fn query(d: *Device, id: ?*const GUID, out: *P) HR {
    return QueryInterface(&d.a, id, out);
}

// THE SINK (USER.ZDL's message loop)

pub fn startSink() void {
    if (sink_on) return;
    const u = core.U() orelse return;
    u.zdos_user_input_sink(sink, 0);
    sink_on = true;
}

fn rawMouse(on: bool) void {
    const u = core.U() orelse return;
    u.zdos_user_input_sink(sink, @intFromBool(on));
}

fn sink(kind: u32, code: u32, x: i32, y: i32, z: i32) callconv(cc) void {
    const now: u32 = @truncate(zdos.millis());
    core.lock();
    defer core.unlock();
    sequence +%= 1;
    if (kind == 0) {
        const i = objects.keyOf(code) orelse return;
        const down = x != 0;
        if (keys_down[i] == down) return; // a repeat
        keys_down[i] = down;
        var it = devices;
        while (it) |d| : (it = d.next) if (d.kind == .keyboard and d.acquired) {
            push(d, i, if (down) 0x80 else 0, now);
            notify(d);
        };
        return;
    }
    const changed = code ^ buttons;
    buttons = code;
    const moves = [3]i32{ x, y, z * 120 };
    var it = devices;
    while (it) |d| : (it = d.next) if (d.kind == .mouse and d.acquired) {
        for (moves, 0..) |m, i| if (m != 0) {
            d.delta[i] +%= m;
            d.pos[i] +%= m;
            push(d, i, @bitCast(if (d.abs) d.pos[i] else m), now);
        };
        for (0..3) |b| if (changed >> @intCast(b) & 1 != 0) {
            push(d, 3 + b, if (code >> @intCast(b) & 1 != 0) 0x80 else 0, now);
        };
        notify(d);
    };
}

// An event of object i, if the format has it and there's a buffer
fn push(d: *Device, i: usize, data: u32, now: u32) void {
    if (d.buf.len == 0 or d.map[i] == unmapped) return;
    if (d.count == d.buf.len) {
        d.head = (d.head + 1) % d.buf.len;
        d.count -= 1;
        d.overflow = true;
    }
    d.buf[(d.head + d.count) % d.buf.len] = .{ .ofs = d.map[i], .data = data, .time = now, .seq = sequence, .app = d.app[i] };
    d.count += 1;
}

fn notify(d: *Device) void {
    if (d.event == 0) return;
    const k = core.K() orelse return;
    _ = k.SetEvent(d.event);
}

// IUNKNOWN

fn QueryInterface(self: *Iface, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return core.E_POINTER;
    o.* = null;
    const d = of(self);
    const A: []const GUID = if (d.v8) &.{core.IID_IDirectInputDevice8A} else &.{ core.IID_IDirectInputDeviceA, core.IID_IDirectInputDevice2A, core.IID_IDirectInputDevice7A };
    const W: []const GUID = if (d.v8) &.{core.IID_IDirectInputDevice8W} else &.{ core.IID_IDirectInputDeviceW, core.IID_IDirectInputDevice2W, core.IID_IDirectInputDevice7W };
    var to: ?*Iface = if (core.same(id, core.IID_IUnknown)) self else null;
    for (A) |x| if (core.same(id, x)) {
        to = &d.a;
    };
    for (W) |x| if (core.same(id, x)) {
        to = &d.w;
    };
    o.* = to orelse return core.DIERR_NOINTERFACE;
    d.refs += 1;
    return core.DI_OK;
}

fn AddRef(self: *Iface) callconv(cc) u32 {
    const d = of(self);
    d.refs += 1;
    return d.refs;
}

fn Release(self: *Iface) callconv(cc) u32 {
    const d = of(self);
    d.refs -= 1;
    if (d.refs > 0) return d.refs;
    _ = Unacquire(self);
    core.lock();
    var at = &devices;
    while (at.*) |x| : (at = &x.next) if (x == d) {
        at.* = d.next;
        break;
    };
    core.unlock();
    if (d.map.len > 0) a.free(d.map);
    if (d.app.len > 0) a.free(d.app);
    if (d.buf.len > 0) a.free(d.buf);
    a.destroy(d);
    return 0;
}

// THE DEVICE AND ITS OBJECTS

fn devType(d: *const Device) u32 {
    // DI8DEVTYPE_ / DIDEVTYPE_, the subtype: PC enhanced, traditional:
    return switch (d.kind.?) {
        .keyboard => if (d.v8) 0x413 else 0x403,
        .mouse => if (d.v8) 0x212 else 0x202,
    };
}

pub fn instanceOf(comptime C: type, k: Kind, v8: bool, out: *objects.DeviceInstance(C)) void {
    const d = Device{ .a = undefined, .w = undefined, .kind = k, .v8 = v8, .version = 0 };
    const size = out.dwSize;
    out.* = std.mem.zeroes(objects.DeviceInstance(C));
    out.dwSize = size;
    out.guidInstance = if (k == .mouse) core.GUID_SysMouse else core.GUID_SysKeyboard;
    out.guidProduct = out.guidInstance;
    out.dwDevType = devType(&d);
    const name = if (k == .mouse) "Mouse" else "Keyboard";
    objects.putName(C, &out.tszInstanceName, name);
    objects.putName(C, &out.tszProductName, name);
    out.wUsagePage = 1;
    out.wUsage = if (k == .mouse) 2 else 6;
}

fn objInstance(comptime C: type, d: *const Device, i: usize, out: *objects.ObjectInstance(C)) void {
    const o = objects.list(d.kind.?)[i];
    const size = out.dwSize;
    out.* = std.mem.zeroes(objects.ObjectInstance(C));
    out.dwSize = size;
    out.guidType = o.guid.*;
    out.dwOfs = if (d.map[i] != unmapped) d.map[i] else o.ofs;
    out.dwType = o.kind;
    out.dwFlags = o.flags;
    objects.putName(C, &out.tszName, o.name);
    out.wUsagePage = o.page;
    out.wUsage = o.usage;
}

// The sizes a structure may have: DirectX 3's, the full one
fn sized(comptime T: type, p: *const anyopaque) bool {
    const n = @as(*align(1) const u32, @ptrCast(p)).*;
    return n == @sizeOf(T) or n == objects.dx3Size(T);
}

// The object dwObj, dwHow name (DIPH_); null: the device
const Found = union(enum) { device, obj: usize, none };

fn find(d: *const Device, obj: u32, how: u32) Found {
    const l = objects.list(d.kind.?);
    switch (how) {
        DIPH_DEVICE => return if (obj == 0) .device else .none,
        DIPH_BYOFFSET => for (l, 0..) |o, i| {
            const at = if (d.formatted) d.map[i] else o.ofs;
            if (at == obj) return .{ .obj = i };
        },
        DIPH_BYID => for (l, 0..) |o, i| {
            if (o.kind & 0xFFFF00 == obj & 0xFFFF00 and o.kind & obj & 0xFF != 0) return .{ .obj = i };
        },
        DIPH_BYUSAGE => for (l, 0..) |o, i| {
            if (o.usage != 0 and obj == @as(u32, o.page) << 16 | o.usage) return .{ .obj = i };
        },
        else => {},
    }
    return .none;
}

fn ready(d: *const Device) bool {
    return d.kind != null;
}

fn GetCapabilities(self: *Iface, caps: ?*anyopaque) callconv(cc) HR {
    const d = of(self);
    if (!ready(d)) return core.DIERR_NOTINITIALIZED;
    const c: [*]align(1) u32 = @ptrCast(caps orelse return core.E_POINTER);
    if (c[0] != 24 and c[0] != 44) return core.DIERR_INVALIDPARAM;
    const n = c[0] / 4;
    @memset(c[1..n], 0);
    c[1] = DIDC_ATTACHED;
    c[2] = devType(d);
    c[3] = if (d.kind == .mouse) 3 else 0;
    c[4] = if (d.kind == .mouse) objects.mouse_buttons else objects.keyboard.len;
    return core.DI_OK;
}

const ObjCallback = *const fn (*const anyopaque, P) callconv(cc) BOOL;

fn EnumObjects(self: *Iface, cb: ?ObjCallback, ref: P, flags: u32) callconv(cc) HR {
    const d = of(self);
    if (!ready(d)) return core.DIERR_NOTINITIALIZED;
    const f = cb orelse return core.DIERR_INVALIDPARAM;
    // force feedback, output, collections: none of these:
    if (flags & 0x1F000040 != 0) return core.DI_OK;
    const t = flags & 0xFF;
    for (objects.list(d.kind.?), 0..) |o, i| {
        if (t != 0 and o.kind & t == 0) continue;
        const go = if (wide(self)) each(u16, d, i, f, ref) else each(u8, d, i, f, ref);
        if (!go) break;
    }
    return core.DI_OK;
}

fn each(comptime C: type, d: *const Device, i: usize, f: ObjCallback, ref: P) bool {
    var x: objects.ObjectInstance(C) = undefined;
    x.dwSize = if (d.version >= 0x500) @sizeOf(@TypeOf(x)) else objects.dx3Size(@TypeOf(x));
    objInstance(C, d, i, &x);
    return f(&x, ref) != 0;
}

fn GetObjectInfo(self: *Iface, out: ?*anyopaque, obj: u32, how: u32) callconv(cc) HR {
    const d = of(self);
    if (!ready(d)) return core.DIERR_NOTINITIALIZED;
    const p = out orelse return core.E_POINTER;
    const i = switch (find(d, obj, how)) {
        .obj => |i| i,
        .device => return core.DIERR_INVALIDPARAM,
        .none => return core.DIERR_NOTFOUND,
    };
    if (wide(self)) return info(u16, d, i, p);
    return info(u8, d, i, p);
}

fn info(comptime C: type, d: *const Device, i: usize, p: *anyopaque) HR {
    const T = objects.ObjectInstance(C);
    if (!sized(T, p)) return core.DIERR_INVALIDPARAM;
    var x: T = undefined;
    const want = @as(*align(1) const u32, @ptrCast(p)).*;
    x.dwSize = want;
    objInstance(C, d, i, &x);
    @memcpy(@as([*]u8, @ptrCast(p))[0..want], std.mem.asBytes(&x)[0..want]);
    return core.DI_OK;
}

fn GetDeviceInfo(self: *Iface, out: ?*anyopaque) callconv(cc) HR {
    const d = of(self);
    if (!ready(d)) return core.DIERR_NOTINITIALIZED;
    const p = out orelse return core.E_POINTER;
    if (wide(self)) return devInfo(u16, d, p);
    return devInfo(u8, d, p);
}

fn devInfo(comptime C: type, d: *const Device, p: *anyopaque) HR {
    const T = objects.DeviceInstance(C);
    if (!sized(T, p)) return core.DIERR_INVALIDPARAM;
    var x: T = undefined;
    const want = @as(*align(1) const u32, @ptrCast(p)).*;
    x.dwSize = want;
    instanceOf(C, d.kind.?, d.v8, &x);
    @memcpy(@as([*]u8, @ptrCast(p))[0..want], std.mem.asBytes(&x)[0..want]);
    return core.DI_OK;
}

// THE DATA FORMAT: each of its objects matched to one of the
// device's (by GUID, type, instance), in order

fn sameGuid(x: ?*const GUID, y: *const GUID) bool {
    const p = x orelse return true;
    return std.mem.eql(u8, std.mem.asBytes(p), std.mem.asBytes(y));
}

fn typeFits(want: u32, have: u32) bool {
    const t = want & 0xFF;
    if (t == 0) return true;
    if (t & objects.DIDFT_AXIS != 0 and have & objects.DIDFT_AXIS != 0) return true;
    if (t & objects.DIDFT_BUTTON != 0 and have & objects.DIDFT_BUTTON != 0) return true;
    return t & have & objects.DIDFT_POV != 0;
}

fn SetDataFormat(self: *Iface, fmt: ?*const objects.DIDATAFORMAT) callconv(cc) HR {
    const d = of(self);
    if (!ready(d)) return core.DIERR_NOTINITIALIZED;
    const f = fmt orelse return core.E_POINTER;
    if (d.acquired) return core.DIERR_ACQUIRED;
    if (f.dwSize != @sizeOf(objects.DIDATAFORMAT) or f.dwObjSize != @sizeOf(objects.DIOBJECTDATAFORMAT)) return core.DIERR_INVALIDPARAM;
    if (f.dwDataSize % 4 != 0 or f.dwDataSize > 65536) return core.DIERR_INVALIDPARAM;
    const l = objects.list(d.kind.?);
    var map: [objects.keyboard.len]u32 = undefined;
    @memset(map[0..l.len], unmapped);
    const objs = if (f.dwNumObjs > 0) (f.rgodf orelse return core.DIERR_INVALIDPARAM)[0..f.dwNumObjs] else &[_]objects.DIOBJECTDATAFORMAT{};
    for (objs) |x| {
        const any = x.dwType & objects.DIDFT_ANYINSTANCE == objects.DIDFT_ANYINSTANCE;
        const inst = x.dwType >> 8 & 0xFFFF;
        const hit = for (l, 0..) |o, i| {
            if (map[i] != unmapped or !typeFits(x.dwType, o.kind) or !sameGuid(x.pguid, o.guid)) continue;
            if (!any and o.kind >> 8 & 0xFFFF != inst) continue;
            break i;
        } else null;
        const i = hit orelse {
            if (x.dwType & objects.DIDFT_OPTIONAL != 0) continue;
            return core.DIERR_INVALIDPARAM;
        };
        const width: u32 = if (l[i].isAxis()) 4 else 1;
        if (x.dwOfs + width > f.dwDataSize or (width == 4 and x.dwOfs % 4 != 0)) return core.DIERR_INVALIDPARAM;
        map[i] = x.dwOfs;
    }
    core.lock();
    @memcpy(d.map, map[0..l.len]);
    d.size = f.dwDataSize;
    d.formatted = true;
    if (f.dwFlags & objects.DIDF_ABSAXIS != 0) d.abs = true;
    if (f.dwFlags & objects.DIDF_RELAXIS != 0) d.abs = false;
    core.unlock();
    return core.DI_OK;
}

// COOPERATIVE LEVELS AND ACQUIRING

fn SetCooperativeLevel(self: *Iface, hwnd: HWND, level: u32) callconv(cc) HR {
    const d = of(self);
    if (!ready(d)) return core.DIERR_NOTINITIALIZED;
    const ex = level & (DISCL_EXCLUSIVE | DISCL_NONEXCLUSIVE);
    const fg = level & (DISCL_FOREGROUND | DISCL_BACKGROUND);
    if (ex == 0 or ex == DISCL_EXCLUSIVE | DISCL_NONEXCLUSIVE) return core.DIERR_INVALIDPARAM;
    if (fg == 0 or fg == DISCL_FOREGROUND | DISCL_BACKGROUND) return core.DIERR_INVALIDPARAM;
    if (level & ~@as(u32, 0x1F) != 0) return core.DIERR_INVALIDPARAM;
    // background exclusive: Windows' keyboard and mouse refuse it:
    if (ex == DISCL_EXCLUSIVE and fg == DISCL_BACKGROUND) return core.DIERR_UNSUPPORTED;
    if (d.acquired) return core.DIERR_ACQUIRED;
    // a window of the program's for the foreground and exclusive;
    // background nonexclusive takes any, none too:
    if (hwnd != 0 or level != DISCL_NONEXCLUSIVE | DISCL_BACKGROUND) {
        const u = core.U() orelse return core.E_HANDLE;
        if (hwnd == 0 or u.IsWindow(hwnd) == 0) return core.E_HANDLE;
    }
    d.hwnd = hwnd;
    d.level = level;
    return core.DI_OK;
}

// The window's top level window is the program's active one
fn foreground(d: *const Device) bool {
    if (d.level & DISCL_FOREGROUND == 0) return true;
    const u = core.U() orelse return false;
    const fg = u.GetForegroundWindow();
    return fg != 0 and fg == u.GetAncestor(d.hwnd, GA_ROOT);
}

fn exclusive(d: *const Device) bool {
    return d.level & DISCL_EXCLUSIVE != 0;
}

fn Acquire(self: *Iface) callconv(cc) HR {
    const d = of(self);
    if (!ready(d)) return core.DIERR_NOTINITIALIZED;
    if (!d.formatted) return core.DIERR_INVALIDPARAM;
    if (d.acquired) return core.DI_NOEFFECT;
    if (!foreground(d)) return core.DIERR_OTHERAPPHASPRIO;
    core.lock();
    // one exclusive device of a kind at a time:
    var it = devices;
    while (it) |x| : (it = x.next) if (x != d and x.kind == d.kind and x.acquired and exclusive(x) and exclusive(d)) {
        core.unlock();
        return core.DIERR_OTHERAPPHASPRIO;
    };
    d.acquired = true;
    d.delta = .{ 0, 0, 0 };
    d.head = 0;
    d.count = 0;
    d.overflow = false;
    core.unlock();
    if (d.kind == .mouse) {
        mice_acquired += 1;
        if (mice_acquired == 1) rawMouse(true);
        // the pointer hidden, as Windows' exclusive mouse:
        if (exclusive(d)) if (core.U()) |u| {
            _ = u.ShowCursor(0);
            d.hidden = true;
        };
    }
    return core.DI_OK;
}

fn Unacquire(self: *Iface) callconv(cc) HR {
    const d = of(self);
    if (!ready(d) or !d.acquired) return core.DI_NOEFFECT;
    core.lock();
    d.acquired = false;
    core.unlock();
    if (d.kind == .mouse) {
        mice_acquired -= 1;
        if (mice_acquired == 0) rawMouse(false);
        if (d.hidden) if (core.U()) |u| {
            _ = u.ShowCursor(1);
            d.hidden = false;
        };
    }
    return core.DI_OK;
}

// Acquired still: lost with the foreground
fn check(self: *Iface) HR {
    const d = of(self);
    if (!ready(d)) return core.DIERR_NOTINITIALIZED;
    if (!d.acquired) return core.DIERR_NOTACQUIRED;
    if (!foreground(d)) {
        _ = Unacquire(self);
        return core.DIERR_INPUTLOST;
    }
    return core.DI_OK;
}

// THE DATA

fn GetDeviceState(self: *Iface, n: u32, data: P) callconv(cc) HR {
    const r = check(self);
    if (r != core.DI_OK) return r;
    const d = of(self);
    const out: [*]u8 = @ptrCast(data orelse return core.E_POINTER);
    if (n != d.size) return core.DIERR_INVALIDPARAM;
    @memset(out[0..n], 0);
    core.lock();
    defer core.unlock();
    const l = objects.list(d.kind.?);
    for (l, 0..) |o, i| {
        const at = d.map[i];
        if (at == unmapped) continue;
        if (d.kind == .keyboard) {
            out[at] = if (keys_down[i]) 0x80 else 0;
        } else if (o.isAxis()) {
            const v = if (d.abs) d.pos[i] else d.delta[i];
            std.mem.writeInt(i32, out[at..][0..4], v, .little);
        } else {
            out[at] = if (buttons >> @intCast(i - 3) & 1 != 0) 0x80 else 0;
        }
    }
    d.delta = .{ 0, 0, 0 };
    return core.DI_OK;
}

fn GetDeviceData(self: *Iface, size: u32, data: P, inout: ?*u32, flags: u32) callconv(cc) HR {
    const d = of(self);
    if (!ready(d)) return core.DIERR_NOTINITIALIZED;
    const io = inout orelse return core.E_POINTER;
    // DIDEVICEOBJECTDATA_DX3's, DIDEVICEOBJECTDATA's (uAppData):
    if (size != 16 and size != 16 + @sizeOf(usize)) return core.DIERR_INVALIDPARAM;
    if (flags & ~@as(u32, DIGDD_PEEK) != 0) return core.DIERR_INVALIDPARAM;
    if (d.buf.len == 0) return core.DIERR_NOTBUFFERED;
    const r = check(self);
    if (r != core.DI_OK) return r;
    core.lock();
    defer core.unlock();
    const n = @min(io.*, d.count);
    if (data) |p| {
        const out: [*]u8 = @ptrCast(p);
        for (0..n) |k| {
            const e = d.buf[(d.head + k) % d.buf.len];
            const at = out + k * size;
            const words: [*]align(1) u32 = @ptrCast(at);
            words[0] = e.ofs;
            words[1] = e.data;
            words[2] = e.time;
            words[3] = e.seq;
            if (size > 16) @as(*align(1) usize, @ptrCast(at + 16)).* = e.app;
        }
    }
    io.* = @intCast(n);
    const lost = d.overflow;
    if (flags & DIGDD_PEEK == 0) {
        d.head = (d.head + n) % d.buf.len;
        d.count -= n;
        d.overflow = false;
    }
    return if (lost) core.DI_NOEFFECT else core.DI_OK;
}

fn SetEventNotification(self: *Iface, h: HANDLE) callconv(cc) HR {
    const d = of(self);
    if (!ready(d)) return core.DIERR_NOTINITIALIZED;
    if (d.acquired) return core.DIERR_ACQUIRED;
    core.lock();
    d.event = h;
    core.unlock();
    return core.DI_OK;
}

fn Poll(self: *Iface) callconv(cc) HR {
    const r = check(self);
    if (r != core.DI_OK) return r;
    // keyboard and mouse: interrupt driven, nothing to poll:
    return core.DI_NOEFFECT;
}

// PROPERTIES: DIPROP_ (MAKEDIPROP numbers)

const DIPROP_BUFFERSIZE = 1;
const DIPROP_AXISMODE = 2;
const DIPROP_GRANULARITY = 3;
const DIPROP_RANGE = 4;
const DIPROP_GUIDANDPATH = 12;
const DIPROP_INSTANCENAME = 13;
const DIPROP_PRODUCTNAME = 14;
const DIPROP_KEYNAME = 20;
const DIPROP_APPDATA = 22;
const DIPROP_SCANCODE = 23;
const DIPROP_USERNAME = 25;
const DIPROPRANGE_NOMIN: u32 = 0x80000000;
const DIPROPRANGE_NOMAX: u32 = 0x7FFFFFFF;
const dword_size = 20;
const range_size = 24;
const string_size = 16 + 520;
const path_size = 16 + 16 + 520;
const pointer_size = 16 + @sizeOf(usize);

fn header(h: *const objects.DIPROPHEADER, size: u32) bool {
    return h.dwHeaderSize == 16 and h.dwSize == size;
}

fn putWide(out: [*]u8, s: []const u8) void {
    const o: [*]align(1) u16 = @ptrCast(out);
    for (s, 0..) |c, i| o[i] = c;
    o[s.len] = 0;
}

fn GetProperty(self: *Iface, prop: usize, hp: ?*objects.DIPROPHEADER) callconv(cc) HR {
    const d = of(self);
    if (!ready(d)) return core.DIERR_NOTINITIALIZED;
    const h = hp orelse return core.E_POINTER;
    if (h.dwHeaderSize != 16) return core.DIERR_INVALIDPARAM;
    // a GUID of the program's: no such property here:
    if (prop > 0xFFFF) return core.DIERR_UNSUPPORTED;
    const f = find(d, h.dwObj, h.dwHow);
    if (f == .none) return core.DIERR_NOTFOUND;
    const body: [*]u8 = @as([*]u8, @ptrCast(h)) + 16;
    const words: [*]align(1) u32 = @ptrCast(body);
    switch (prop) {
        DIPROP_BUFFERSIZE, DIPROP_AXISMODE => {
            if (!header(h, dword_size) or f != .device) return core.DIERR_INVALIDPARAM;
            // DIPROPAXISMODE_ABS 0, _REL 1:
            words[0] = if (prop == DIPROP_BUFFERSIZE) @intCast(d.buf.len) else @intFromBool(!d.abs);
        },
        DIPROP_GRANULARITY => {
            if (!header(h, dword_size)) return core.DIERR_INVALIDPARAM;
            const i = if (f == .obj) f.obj else return core.DIERR_INVALIDPARAM;
            if (!objects.list(d.kind.?)[i].isAxis()) return core.DIERR_UNSUPPORTED;
            words[0] = if (i == 2) 120 else 1;
        },
        DIPROP_RANGE => {
            if (!header(h, range_size)) return core.DIERR_INVALIDPARAM;
            const i = if (f == .obj) f.obj else return core.DIERR_INVALIDPARAM;
            if (!objects.list(d.kind.?)[i].isAxis()) return core.DIERR_UNSUPPORTED;
            words[0] = DIPROPRANGE_NOMIN;
            words[1] = DIPROPRANGE_NOMAX;
        },
        DIPROP_INSTANCENAME, DIPROP_PRODUCTNAME => {
            if (!header(h, string_size) or f != .device) return core.DIERR_INVALIDPARAM;
            putWide(body, if (d.kind == .mouse) "Mouse" else "Keyboard");
        },
        DIPROP_USERNAME => {
            if (!header(h, string_size) or f != .device) return core.DIERR_INVALIDPARAM;
            putWide(body, "");
            return core.DI_NOEFFECT;
        },
        DIPROP_GUIDANDPATH => {
            if (!header(h, path_size) or f != .device) return core.DIERR_INVALIDPARAM;
            const g = if (d.kind == .mouse) core.GUID_MouseClass else core.GUID_KeyboardClass;
            @memcpy(body[0..16], std.mem.asBytes(&g));
            putWide(body + 16, if (d.kind == .mouse) "\\\\?\\ZDOS#Mouse#0" else "\\\\?\\ZDOS#Keyboard#0");
        },
        DIPROP_KEYNAME, DIPROP_SCANCODE => {
            if (d.kind != .keyboard) return core.DIERR_UNSUPPORTED;
            const i = if (f == .obj) f.obj else return core.DIERR_INVALIDPARAM;
            const o = objects.keyboard[i];
            if (prop == DIPROP_SCANCODE) {
                if (!header(h, dword_size)) return core.DIERR_INVALIDPARAM;
                words[0] = objects.scanOf(o.ofs);
            } else {
                if (!header(h, string_size)) return core.DIERR_INVALIDPARAM;
                putWide(body, o.name);
            }
        },
        DIPROP_APPDATA => {
            if (!header(h, pointer_size)) return core.DIERR_INVALIDPARAM;
            const i = if (f == .obj) f.obj else return core.DIERR_INVALIDPARAM;
            @as(*align(1) usize, @ptrCast(body)).* = d.app[i];
        },
        else => return core.DIERR_UNSUPPORTED,
    }
    return core.DI_OK;
}

fn SetProperty(self: *Iface, prop: usize, hp: ?*const objects.DIPROPHEADER) callconv(cc) HR {
    const d = of(self);
    if (!ready(d)) return core.DIERR_NOTINITIALIZED;
    const h = hp orelse return core.E_POINTER;
    if (h.dwHeaderSize != 16) return core.DIERR_INVALIDPARAM;
    if (prop > 0xFFFF) return core.DIERR_UNSUPPORTED;
    const f = find(d, h.dwObj, h.dwHow);
    if (f == .none) return core.DIERR_NOTFOUND;
    const body: [*]const u8 = @as([*]const u8, @ptrCast(h)) + 16;
    const v = std.mem.readInt(u32, body[0..4], .little);
    switch (prop) {
        DIPROP_BUFFERSIZE => {
            if (!header(h, dword_size) or f != .device) return core.DIERR_INVALIDPARAM;
            if (d.acquired) return core.DIERR_ACQUIRED;
            const n = @min(v, max_buffer);
            const buf: []Event = if (n > 0) a.alloc(Event, n) catch return core.DIERR_OUTOFMEMORY else &.{};
            core.lock();
            const old = d.buf;
            d.buf = buf;
            d.head = 0;
            d.count = 0;
            core.unlock();
            if (old.len > 0) a.free(old);
        },
        DIPROP_AXISMODE => {
            if (!header(h, dword_size) or f != .device) return core.DIERR_INVALIDPARAM;
            if (d.kind != .mouse) return core.DIERR_UNSUPPORTED;
            if (d.acquired) return core.DIERR_ACQUIRED;
            if (v > 1) return core.DIERR_INVALIDPARAM;
            d.abs = v == 0;
        },
        DIPROP_APPDATA => {
            if (!header(h, pointer_size)) return core.DIERR_INVALIDPARAM;
            const i = if (f == .obj) f.obj else return core.DIERR_INVALIDPARAM;
            if (d.acquired) return core.DIERR_ACQUIRED;
            d.app[i] = std.mem.readInt(usize, body[0..@sizeOf(usize)], .little);
        },
        DIPROP_INSTANCENAME => return core.DI_NOEFFECT,
        DIPROP_GRANULARITY, DIPROP_GUIDANDPATH, DIPROP_PRODUCTNAME, DIPROP_KEYNAME, DIPROP_SCANCODE => return core.DIERR_READONLY,
        else => return core.DIERR_UNSUPPORTED,
    }
    return core.DI_OK;
}

// THE REST: no control panel of its own, no force feedback, no
// output, no action maps

fn RunControlPanel(self: *Iface, _: HWND, flags: u32) callconv(cc) HR {
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return if (flags != 0) core.DIERR_INVALIDPARAM else core.DI_OK;
}

// A CoCreateInstance device's kind and version
fn Initialize(self: *Iface, _: HANDLE, ver: u32, id: ?*const GUID) callconv(cc) HR {
    const d = of(self);
    if (ver == 0) return core.DIERR_NOTINITIALIZED;
    if (d.v8 and ver < 0x800) return core.DIERR_OLDDIRECTINPUTVERSION;
    if (d.v8 and ver > 0x800) return core.DIERR_BETADIRECTINPUTVERSION;
    if (!d.v8 and ver > 0x700) return core.DIERR_BETADIRECTINPUTVERSION;
    const k = kindOf(id) orelse return core.DIERR_DEVICENOTREG;
    if (d.kind) |have| return if (have == k) core.S_FALSE else core.DIERR_INVALIDPARAM;
    d.version = ver;
    return if (setUp(d, k)) core.DI_OK else core.DIERR_OUTOFMEMORY;
}

pub fn kindOf(id: ?*const GUID) ?Kind {
    if (core.same(id, core.GUID_SysKeyboard) or core.same(id, core.GUID_SysKeyboardEm) or core.same(id, core.GUID_SysKeyboardEm2)) return .keyboard;
    if (core.same(id, core.GUID_SysMouse) or core.same(id, core.GUID_SysMouseEm) or core.same(id, core.GUID_SysMouseEm2)) return .mouse;
    return null;
}

fn CreateEffect(self: *Iface, _: ?*const GUID, _: P, out: ?*P, _: P) callconv(cc) HR {
    if (out) |o| o.* = null;
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_UNSUPPORTED;
}

// None to list:
fn EnumEffects(self: *Iface, _: P, _: P, _: u32) callconv(cc) HR {
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return core.DI_OK;
}

fn GetEffectInfo(self: *Iface, _: P, _: ?*const GUID) callconv(cc) HR {
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_DEVICENOTREG;
}

fn GetForceFeedbackState(self: *Iface, _: ?*u32) callconv(cc) HR {
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_UNSUPPORTED;
}

fn SendForceFeedbackCommand(self: *Iface, _: u32) callconv(cc) HR {
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_UNSUPPORTED;
}

fn EnumCreatedEffectObjects(self: *Iface, _: P, _: P, flags: u32) callconv(cc) HR {
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return if (flags != 0) core.DIERR_INVALIDPARAM else core.DI_OK;
}

fn Escape(self: *Iface, _: P) callconv(cc) HR {
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_UNSUPPORTED;
}

fn SendDeviceData(self: *Iface, _: u32, _: P, n: ?*u32, _: u32) callconv(cc) HR {
    if (n) |x| x.* = 0;
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_UNSUPPORTED;
}

fn EnumEffectsInFile(self: *Iface, _: P, _: P, _: P, _: u32) callconv(cc) HR {
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_UNSUPPORTED;
}

fn WriteEffectToFile(self: *Iface, _: P, _: u32, _: P, _: u32) callconv(cc) HR {
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_UNSUPPORTED;
}

fn BuildActionMap(self: *Iface, _: P, _: P, _: u32) callconv(cc) HR {
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_UNSUPPORTED;
}

fn SetActionMap(self: *Iface, _: P, _: P, _: u32) callconv(cc) HR {
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_UNSUPPORTED;
}

fn GetImageInfo(self: *Iface, _: P) callconv(cc) HR {
    if (!ready(of(self))) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_UNSUPPORTED;
}

// THE TABLE: IDirectInputDevice8's methods, the older ones' first
const Vtbl = extern struct {
    QueryInterface: *const fn (*Iface, ?*const GUID, ?*P) callconv(cc) HR = QueryInterface,
    AddRef: *const fn (*Iface) callconv(cc) u32 = AddRef,
    Release: *const fn (*Iface) callconv(cc) u32 = Release,
    GetCapabilities: *const fn (*Iface, ?*anyopaque) callconv(cc) HR = GetCapabilities,
    EnumObjects: *const fn (*Iface, ?ObjCallback, P, u32) callconv(cc) HR = EnumObjects,
    GetProperty: *const fn (*Iface, usize, ?*objects.DIPROPHEADER) callconv(cc) HR = GetProperty,
    SetProperty: *const fn (*Iface, usize, ?*const objects.DIPROPHEADER) callconv(cc) HR = SetProperty,
    Acquire: *const fn (*Iface) callconv(cc) HR = Acquire,
    Unacquire: *const fn (*Iface) callconv(cc) HR = Unacquire,
    GetDeviceState: *const fn (*Iface, u32, P) callconv(cc) HR = GetDeviceState,
    GetDeviceData: *const fn (*Iface, u32, P, ?*u32, u32) callconv(cc) HR = GetDeviceData,
    SetDataFormat: *const fn (*Iface, ?*const objects.DIDATAFORMAT) callconv(cc) HR = SetDataFormat,
    SetEventNotification: *const fn (*Iface, HANDLE) callconv(cc) HR = SetEventNotification,
    SetCooperativeLevel: *const fn (*Iface, HWND, u32) callconv(cc) HR = SetCooperativeLevel,
    GetObjectInfo: *const fn (*Iface, ?*anyopaque, u32, u32) callconv(cc) HR = GetObjectInfo,
    GetDeviceInfo: *const fn (*Iface, ?*anyopaque) callconv(cc) HR = GetDeviceInfo,
    RunControlPanel: *const fn (*Iface, HWND, u32) callconv(cc) HR = RunControlPanel,
    Initialize: *const fn (*Iface, HANDLE, u32, ?*const GUID) callconv(cc) HR = Initialize,
    // 2:
    CreateEffect: *const fn (*Iface, ?*const GUID, P, ?*P, P) callconv(cc) HR = CreateEffect,
    EnumEffects: *const fn (*Iface, P, P, u32) callconv(cc) HR = EnumEffects,
    GetEffectInfo: *const fn (*Iface, P, ?*const GUID) callconv(cc) HR = GetEffectInfo,
    GetForceFeedbackState: *const fn (*Iface, ?*u32) callconv(cc) HR = GetForceFeedbackState,
    SendForceFeedbackCommand: *const fn (*Iface, u32) callconv(cc) HR = SendForceFeedbackCommand,
    EnumCreatedEffectObjects: *const fn (*Iface, P, P, u32) callconv(cc) HR = EnumCreatedEffectObjects,
    Escape: *const fn (*Iface, P) callconv(cc) HR = Escape,
    Poll: *const fn (*Iface) callconv(cc) HR = Poll,
    SendDeviceData: *const fn (*Iface, u32, P, ?*u32, u32) callconv(cc) HR = SendDeviceData,
    // 7:
    EnumEffectsInFile: *const fn (*Iface, P, P, P, u32) callconv(cc) HR = EnumEffectsInFile,
    WriteEffectToFile: *const fn (*Iface, P, u32, P, u32) callconv(cc) HR = WriteEffectToFile,
    // 8:
    BuildActionMap: *const fn (*Iface, P, P, u32) callconv(cc) HR = BuildActionMap,
    SetActionMap: *const fn (*Iface, P, P, u32) callconv(cc) HR = SetActionMap,
    GetImageInfo: *const fn (*Iface, P) callconv(cc) HR = GetImageInfo,
};
const vtbl = Vtbl{};
