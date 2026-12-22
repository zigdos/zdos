// THE DIRECTINPUT OBJECTS: IDirectInput 1, 2 and 7 (dinput's) and
// IDirectInput8 (dinput8's), A and W; the devices they create and
// list are the system keyboard and mouse, and the gamepads
const std = @import("std");
const core = @import("../dinput.zig");
const device = @import("device.zig");
const objects = @import("objects.zig");
const pads = @import("pads.zig");
const cc = core.cc;
const a = core.a;
const GUID = core.GUID;
const HR = core.HR;
const P = core.P;
const BOOL = core.BOOL;
const HANDLE = core.HANDLE;
const HWND = core.HWND;
const Iface = core.Iface;

pub const Input = struct {
    a: Iface,
    w: Iface,
    refs: u32 = 1,
    v8: bool,
    version: u32 = 0, // 0: till Initialize
};

fn of(self: *Iface) *Input {
    return @ptrCast(@alignCast(self.owner));
}

fn wide(self: *Iface) bool {
    return self == &of(self).w;
}

pub fn new(v8: bool) ?*Input {
    const x = a.create(Input) catch return null;
    const t: *const anyopaque = if (v8) &vtbl8 else &vtbl7;
    x.* = .{ .a = .{ .vtbl = t, .owner = x }, .w = .{ .vtbl = t, .owner = x }, .v8 = v8 };
    return x;
}

pub fn drop(x: *Input) void {
    _ = Release(&x.a);
}

pub fn query(x: *Input, id: ?*const GUID, out: *P) HR {
    return QueryInterface(&x.a, id, out);
}

// The version a program asks for: dinput8's 8.0, dinput's 3.0-7.0
pub fn init(x: *Input, ver: u32) HR {
    if (ver == 0) return core.DIERR_NOTINITIALIZED;
    if (x.v8) {
        if (ver < 0x800) return core.DIERR_OLDDIRECTINPUTVERSION;
        if (ver > 0x800) return core.DIERR_BETADIRECTINPUTVERSION;
    } else {
        if (ver < 0x300) return core.DIERR_OLDDIRECTINPUTVERSION;
        if (ver > 0x700) return core.DIERR_BETADIRECTINPUTVERSION;
    }
    x.version = ver;
    device.startSink();
    return core.DI_OK;
}

// IUNKNOWN

fn QueryInterface(self: *Iface, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return core.E_POINTER;
    o.* = null;
    const x = of(self);
    const A: []const GUID = if (x.v8) &.{core.IID_IDirectInput8A} else &.{ core.IID_IDirectInputA, core.IID_IDirectInput2A, core.IID_IDirectInput7A };
    const W: []const GUID = if (x.v8) &.{core.IID_IDirectInput8W} else &.{ core.IID_IDirectInputW, core.IID_IDirectInput2W, core.IID_IDirectInput7W };
    var to: ?*Iface = if (core.same(id, core.IID_IUnknown)) self else null;
    for (A) |g| if (core.same(id, g)) {
        to = &x.a;
    };
    for (W) |g| if (core.same(id, g)) {
        to = &x.w;
    };
    o.* = to orelse return core.DIERR_NOINTERFACE;
    x.refs += 1;
    return core.DI_OK;
}

fn AddRef(self: *Iface) callconv(cc) u32 {
    const x = of(self);
    x.refs += 1;
    return x.refs;
}

fn Release(self: *Iface) callconv(cc) u32 {
    const x = of(self);
    x.refs -= 1;
    if (x.refs > 0) return x.refs;
    a.destroy(x);
    return 0;
}

// DEVICES

fn CreateDevice(self: *Iface, id: ?*const GUID, out: ?*P, _: P) callconv(cc) HR {
    const o = out orelse return core.E_POINTER;
    o.* = null;
    const x = of(self);
    if (x.version == 0) return core.DIERR_NOTINITIALIZED;
    if (id == null) return core.E_POINTER;
    const k = device.named(id) orelse return core.DIERR_DEVICENOTREG;
    const d = device.new(k, x.v8, x.version) orelse return core.DIERR_OUTOFMEMORY;
    o.* = if (wide(self)) &d.w else &d.a;
    return core.DI_OK;
}

fn CreateDeviceEx(self: *Iface, id: ?*const GUID, iid: ?*const GUID, out: ?*P, outer: P) callconv(cc) HR {
    const o = out orelse return core.E_POINTER;
    var p: P = null;
    const r = CreateDevice(self, id, &p, outer);
    o.* = null;
    if (r != core.DI_OK) return r;
    const d: *device.Device = @ptrCast(@alignCast(@as(*Iface, @ptrCast(@alignCast(p.?))).owner));
    const q = device.query(d, iid, o);
    device.drop(d);
    return q;
}

const DIEDFL_FORCEFEEDBACK = 0x100;
const DevCallback = *const fn (*const anyopaque, P) callconv(cc) BOOL;

// Whether a device of kind k is of the type asked (DIDEVTYPE_ or
// DI8DEVCLASS_, or a DI8DEVTYPE_ itself)
fn fits(v8: bool, k: objects.Kind, t: u32) bool {
    const kind = t & 0xFF;
    if (kind == 0) return true;
    if (v8) return switch (kind) {
        2, 0x12 => k == .mouse,
        3, 0x13 => k == .keyboard,
        4, 0x15 => k == .joystick,
        else => false,
    };
    return switch (kind) {
        2 => k == .mouse,
        3 => k == .keyboard,
        4 => k == .joystick,
        else => false,
    };
}

fn EnumDevices(self: *Iface, t: u32, cb: ?DevCallback, ref: P, flags: u32) callconv(cc) HR {
    const x = of(self);
    if (x.version == 0) return core.DIERR_NOTINITIALIZED;
    const f = cb orelse return core.DIERR_INVALIDPARAM;
    if (flags & ~@as(u32, 0x70101) != 0) return core.DIERR_INVALIDPARAM;
    if (flags & DIEDFL_FORCEFEEDBACK != 0) return core.DI_OK;
    var i: u32 = 0;
    while (true) : (i += 1) {
        const k: device.Which = switch (i) {
            0 => .{ .kind = .mouse },
            1 => .{ .kind = .keyboard },
            else => .{ .kind = .joystick, .pad = pads.at(i - 2) orelse break },
        };
        if (!fits(x.v8, k.kind, t)) continue;
        const go = if (wide(self)) one(u16, x, k, f, ref) else one(u8, x, k, f, ref);
        if (!go) break;
    }
    return core.DI_OK;
}

fn one(comptime C: type, x: *const Input, k: device.Which, f: DevCallback, ref: P) bool {
    var i: objects.DeviceInstance(C) = undefined;
    i.dwSize = if (x.version >= 0x500) @sizeOf(@TypeOf(i)) else objects.dx3Size(@TypeOf(i));
    device.instanceOf(C, k, x.v8, &i);
    return f(&i, ref) != 0;
}

fn GetDeviceStatus(self: *Iface, id: ?*const GUID) callconv(cc) HR {
    if (of(self).version == 0) return core.DIERR_NOTINITIALIZED;
    if (id == null) return core.E_POINTER;
    return if (device.named(id) != null) core.DI_OK else core.DIERR_DEVICENOTREG;
}

fn RunControlPanel(self: *Iface, _: HWND, flags: u32) callconv(cc) HR {
    if (of(self).version == 0) return core.DIERR_NOTINITIALIZED;
    return if (flags != 0) core.DIERR_INVALIDPARAM else core.DI_OK;
}

fn Initialize(self: *Iface, _: HANDLE, ver: u32) callconv(cc) HR {
    return init(of(self), ver);
}

// A HID device by its name: none
fn FindDevice(self: *Iface, _: ?*const GUID, _: P, out: ?*GUID) callconv(cc) HR {
    if (of(self).version == 0) return core.DIERR_NOTINITIALIZED;
    if (out == null) return core.E_POINTER;
    return core.DIERR_DEVICENOTREG;
}

// Action mapping (8): not here
fn EnumDevicesBySemantics(self: *Iface, _: P, _: P, _: P, _: P, _: u32) callconv(cc) HR {
    if (of(self).version == 0) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_UNSUPPORTED;
}

fn ConfigureDevices(self: *Iface, _: P, _: P, _: u32, _: P) callconv(cc) HR {
    if (of(self).version == 0) return core.DIERR_NOTINITIALIZED;
    return core.DIERR_UNSUPPORTED;
}

// THE TABLES: IDirectInput7's (IDirectInput's and 2's first),
// IDirectInput8's
const Vtbl7 = extern struct {
    QueryInterface: *const fn (*Iface, ?*const GUID, ?*P) callconv(cc) HR = QueryInterface,
    AddRef: *const fn (*Iface) callconv(cc) u32 = AddRef,
    Release: *const fn (*Iface) callconv(cc) u32 = Release,
    CreateDevice: *const fn (*Iface, ?*const GUID, ?*P, P) callconv(cc) HR = CreateDevice,
    EnumDevices: *const fn (*Iface, u32, ?DevCallback, P, u32) callconv(cc) HR = EnumDevices,
    GetDeviceStatus: *const fn (*Iface, ?*const GUID) callconv(cc) HR = GetDeviceStatus,
    RunControlPanel: *const fn (*Iface, HWND, u32) callconv(cc) HR = RunControlPanel,
    Initialize: *const fn (*Iface, HANDLE, u32) callconv(cc) HR = Initialize,
    FindDevice: *const fn (*Iface, ?*const GUID, P, ?*GUID) callconv(cc) HR = FindDevice,
    CreateDeviceEx: *const fn (*Iface, ?*const GUID, ?*const GUID, ?*P, P) callconv(cc) HR = CreateDeviceEx,
};

const Vtbl8 = extern struct {
    QueryInterface: *const fn (*Iface, ?*const GUID, ?*P) callconv(cc) HR = QueryInterface,
    AddRef: *const fn (*Iface) callconv(cc) u32 = AddRef,
    Release: *const fn (*Iface) callconv(cc) u32 = Release,
    CreateDevice: *const fn (*Iface, ?*const GUID, ?*P, P) callconv(cc) HR = CreateDevice,
    EnumDevices: *const fn (*Iface, u32, ?DevCallback, P, u32) callconv(cc) HR = EnumDevices,
    GetDeviceStatus: *const fn (*Iface, ?*const GUID) callconv(cc) HR = GetDeviceStatus,
    RunControlPanel: *const fn (*Iface, HWND, u32) callconv(cc) HR = RunControlPanel,
    Initialize: *const fn (*Iface, HANDLE, u32) callconv(cc) HR = Initialize,
    FindDevice: *const fn (*Iface, ?*const GUID, P, ?*GUID) callconv(cc) HR = FindDevice,
    EnumDevicesBySemantics: *const fn (*Iface, P, P, P, P, u32) callconv(cc) HR = EnumDevicesBySemantics,
    ConfigureDevices: *const fn (*Iface, P, P, u32, P) callconv(cc) HR = ConfigureDevices,
};

const vtbl7 = Vtbl7{};
const vtbl8 = Vtbl8{};
