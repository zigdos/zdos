// 3D SOUND: IDirectSound3DBuffer and IDirectSound3DListener, their
// settings now or deferred (CommitDeferredSettings), and where a
// source is heard: distance attenuation (minimum and maximum
// distance, rolloff), pan from the side it is on, sound cones and
// Doppler's frequency shift. Left-handed: x right, y up, z front.
// No HRTF: the algorithms are pan and level only.
const std = @import("std");
const ds = @import("../dsound.zig");
const mixer = @import("mixer.zig");
const buffer = @import("buffer.zig");
const t = ds.t;
const cc = ds.cc;
const Ifc = ds.Ifc;
const HRESULT = ds.HRESULT;
const V = t.D3DVECTOR;

pub const DS3DMODE_NORMAL = 0;
pub const DS3DMODE_HEADRELATIVE = 1;
pub const DS3DMODE_DISABLE = 2;
const DS3D_IMMEDIATE = 0;
const DS3D_DEFERRED = 1;

// Speed of sound, metres a second
const sound_speed = 343.0;

pub const Source = struct {
    pos: V = .{},
    vel: V = .{},
    in_angle: u32 = 360,
    out_angle: u32 = 360,
    cone: V = .{ .z = 1 },
    out_volume: i32 = 0,
    min: f32 = 1,
    max: f32 = 1e9,
    mode: u32 = DS3DMODE_NORMAL,
};

pub const Listener = struct {
    pos: V = .{},
    vel: V = .{},
    distance: f32 = 1, // metres a unit
    rolloff: f32 = 1,
    doppler: f32 = 1,
    front: V = .{ .z = 1 },
    top: V = .{ .y = 1 },
};

// What the mixer uses, and what the program set last
pub var listener: Listener = .{};
var listener_next: Listener = .{};

// Hundredths of a decibel as a gain; -10000: silence
pub fn db(v: i32) f32 {
    if (v <= -10000) return 0;
    if (v >= 0) return 1;
    return @exp(@as(f32, @floatFromInt(v)) * (std.math.ln10 / 2000.0));
}

fn dot(x: V, y: V) f32 {
    return x.x * y.x + x.y * y.y + x.z * y.z;
}

fn sub(x: V, y: V) V {
    return .{ .x = x.x - y.x, .y = x.y - y.y, .z = x.z - y.z };
}

fn cross(x: V, y: V) V {
    return .{ .x = x.y * y.z - x.z * y.y, .y = x.z * y.x - x.x * y.z, .z = x.x * y.y - x.y * y.x };
}

fn len(x: V) f32 {
    return @sqrt(dot(x, x));
}

fn unit(x: V) V {
    const l = len(x);
    if (l == 0) return .{};
    return .{ .x = x.x / l, .y = x.y / l, .z = x.z / l };
}

pub const Placed = struct { l: f32, r: f32, ratio: f32 };

// The left and right gains and the frequency ratio of a source
pub fn place(s: *const Source, l: *const Listener, mute_beyond: bool) Placed {
    // the source from the listener, in the world and the head:
    var world: V = undefined;
    var head: V = undefined;
    const vs = s.vel;
    var vl = l.vel;
    if (s.mode == DS3DMODE_HEADRELATIVE) {
        head = s.pos;
        world = s.pos;
        vl = .{};
    } else {
        world = sub(s.pos, l.pos);
        const f = unit(l.front);
        const right = unit(cross(l.top, f));
        const up = cross(f, right);
        head = .{ .x = dot(world, right), .y = dot(world, up), .z = dot(world, f) };
    }
    const d = len(head);
    // distance: the rolloff's inverse law past the minimum:
    var g: f32 = 1;
    if (d > s.min) {
        const dd = @min(d, @max(s.max, s.min));
        g = s.min / (s.min + l.rolloff * (dd - s.min));
    }
    if (mute_beyond and d > s.max) g = 0;
    // the cone: inside full, outside its volume, decibels between:
    if (s.in_angle < 360 or s.out_angle < 360) {
        const to = unit(.{ .x = -world.x, .y = -world.y, .z = -world.z });
        const c = unit(s.cone);
        if (len(to) > 0 and len(c) > 0) {
            const ang = std.math.acos(std.math.clamp(dot(to, c), -1, 1)) * (360.0 / std.math.pi);
            const in: f32 = @floatFromInt(s.in_angle);
            const out: f32 = @floatFromInt(@max(s.out_angle, s.in_angle));
            const ov: f32 = @floatFromInt(s.out_volume);
            const v = if (ang <= in) 0 else if (ang >= out or out == in) ov else ov * (ang - in) / (out - in);
            g *= db(@intFromFloat(v));
        }
    }
    // pan: equal power by the side the source is on:
    const side: f32 = if (d > 0) std.math.clamp(head.x / d, -1, 1) else 0;
    const th = (side + 1) * (std.math.pi / 4.0);
    const gl = @min(1.0, @cos(th) * std.math.sqrt2);
    const gr = @min(1.0, @sin(th) * std.math.sqrt2);
    // Doppler: the speeds along the line between them, in m/s:
    var ratio: f32 = 1;
    if (l.doppler > 0 and d > 0) {
        const u = unit(world);
        const k = l.distance * l.doppler;
        const a = dot(vl, u) * k;
        const b = dot(vs, u) * k;
        if (sound_speed + b > 0) ratio = std.math.clamp((sound_speed + a) / (sound_speed + b), 0.5, 2.0);
    }
    return .{ .l = g * gl, .r = g * gr, .ratio = ratio };
}

// SETTINGS: now (both copies), or deferred (the program's only)

fn setSource(b: *buffer.Buffer, comptime field: []const u8, v: anytype, apply: u32) HRESULT {
    if (apply > DS3D_DEFERRED) return ds.DSERR_INVALIDPARAM;
    mixer.lock.take();
    @field(b.s3d_next, field) = v;
    if (apply == DS3D_IMMEDIATE) @field(b.s3d, field) = v;
    mixer.lock.give();
    return ds.DS_OK;
}

fn setListener(comptime field: []const u8, v: anytype, apply: u32) HRESULT {
    if (apply > DS3D_DEFERRED) return ds.DSERR_INVALIDPARAM;
    mixer.lock.take();
    @field(listener_next, field) = v;
    if (apply == DS3D_IMMEDIATE) @field(listener, field) = v;
    mixer.lock.give();
    return ds.DS_OK;
}

fn bad(x: f32) bool {
    return std.math.isNan(x) or std.math.isInf(x);
}

fn vec(x: f32, y: f32, z: f32) ?V {
    if (bad(x) or bad(y) or bad(z)) return null;
    return .{ .x = x, .y = y, .z = z };
}

// IDIRECTSOUND3DBUFFER

fn src(p: *Ifc) *buffer.Buffer {
    return @fieldParentPtr("b3d", p);
}

fn BGetAllParameters(self: *Ifc, out: ?*t.DS3DBUFFER) callconv(cc) HRESULT {
    const o = out orelse return ds.DSERR_INVALIDPARAM;
    if (o.dwSize != @sizeOf(t.DS3DBUFFER)) return ds.DSERR_INVALIDPARAM;
    const s = src(self).s3d_next;
    o.* = .{ .dwSize = @sizeOf(t.DS3DBUFFER), .vPosition = s.pos, .vVelocity = s.vel, .dwInsideConeAngle = s.in_angle, .dwOutsideConeAngle = s.out_angle, .vConeOrientation = s.cone, .lConeOutsideVolume = s.out_volume, .flMinDistance = s.min, .flMaxDistance = s.max, .dwMode = s.mode };
    return ds.DS_OK;
}

fn BGetConeAngles(self: *Ifc, in: ?*u32, out: ?*u32) callconv(cc) HRESULT {
    const s = src(self).s3d_next;
    if (in == null and out == null) return ds.DSERR_INVALIDPARAM;
    if (in) |x| x.* = s.in_angle;
    if (out) |x| x.* = s.out_angle;
    return ds.DS_OK;
}

fn BGetConeOrientation(self: *Ifc, out: ?*V) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = src(self).s3d_next.cone;
    return ds.DS_OK;
}

fn BGetConeOutsideVolume(self: *Ifc, out: ?*i32) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = src(self).s3d_next.out_volume;
    return ds.DS_OK;
}

fn BGetMaxDistance(self: *Ifc, out: ?*f32) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = src(self).s3d_next.max;
    return ds.DS_OK;
}

fn BGetMinDistance(self: *Ifc, out: ?*f32) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = src(self).s3d_next.min;
    return ds.DS_OK;
}

fn BGetMode(self: *Ifc, out: ?*u32) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = src(self).s3d_next.mode;
    return ds.DS_OK;
}

fn BGetPosition(self: *Ifc, out: ?*V) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = src(self).s3d_next.pos;
    return ds.DS_OK;
}

fn BGetVelocity(self: *Ifc, out: ?*V) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = src(self).s3d_next.vel;
    return ds.DS_OK;
}

fn BSetAllParameters(self: *Ifc, in: ?*const t.DS3DBUFFER, apply: u32) callconv(cc) HRESULT {
    const p = in orelse return ds.DSERR_INVALIDPARAM;
    if (p.dwSize != @sizeOf(t.DS3DBUFFER) or apply > DS3D_DEFERRED) return ds.DSERR_INVALIDPARAM;
    if (p.dwInsideConeAngle > p.dwOutsideConeAngle or p.dwOutsideConeAngle > 360 or p.dwMode > DS3DMODE_DISABLE) return ds.DSERR_INVALIDPARAM;
    if (p.lConeOutsideVolume < -10000 or p.lConeOutsideVolume > 0 or !(p.flMinDistance > 0) or !(p.flMaxDistance > 0)) return ds.DSERR_INVALIDPARAM;
    const s = Source{ .pos = p.vPosition, .vel = p.vVelocity, .in_angle = p.dwInsideConeAngle, .out_angle = p.dwOutsideConeAngle, .cone = p.vConeOrientation, .out_volume = p.lConeOutsideVolume, .min = p.flMinDistance, .max = p.flMaxDistance, .mode = p.dwMode };
    const b = src(self);
    mixer.lock.take();
    b.s3d_next = s;
    if (apply == DS3D_IMMEDIATE) b.s3d = s;
    mixer.lock.give();
    return ds.DS_OK;
}

fn BSetConeAngles(self: *Ifc, in: u32, out: u32, apply: u32) callconv(cc) HRESULT {
    if (in > out or out > 360 or apply > DS3D_DEFERRED) return ds.DSERR_INVALIDPARAM;
    const b = src(self);
    mixer.lock.take();
    b.s3d_next.in_angle = in;
    b.s3d_next.out_angle = out;
    if (apply == DS3D_IMMEDIATE) {
        b.s3d.in_angle = in;
        b.s3d.out_angle = out;
    }
    mixer.lock.give();
    return ds.DS_OK;
}

fn BSetConeOrientation(self: *Ifc, x: f32, y: f32, z: f32, apply: u32) callconv(cc) HRESULT {
    return setSource(src(self), "cone", vec(x, y, z) orelse return ds.DSERR_INVALIDPARAM, apply);
}

fn BSetConeOutsideVolume(self: *Ifc, v: i32, apply: u32) callconv(cc) HRESULT {
    if (v < -10000 or v > 0) return ds.DSERR_INVALIDPARAM;
    return setSource(src(self), "out_volume", v, apply);
}

fn BSetMaxDistance(self: *Ifc, v: f32, apply: u32) callconv(cc) HRESULT {
    if (!(v > 0) or bad(v)) return ds.DSERR_INVALIDPARAM;
    return setSource(src(self), "max", v, apply);
}

fn BSetMinDistance(self: *Ifc, v: f32, apply: u32) callconv(cc) HRESULT {
    if (!(v > 0) or bad(v)) return ds.DSERR_INVALIDPARAM;
    return setSource(src(self), "min", v, apply);
}

fn BSetMode(self: *Ifc, v: u32, apply: u32) callconv(cc) HRESULT {
    if (v > DS3DMODE_DISABLE) return ds.DSERR_INVALIDPARAM;
    return setSource(src(self), "mode", v, apply);
}

fn BSetPosition(self: *Ifc, x: f32, y: f32, z: f32, apply: u32) callconv(cc) HRESULT {
    return setSource(src(self), "pos", vec(x, y, z) orelse return ds.DSERR_INVALIDPARAM, apply);
}

fn BSetVelocity(self: *Ifc, x: f32, y: f32, z: f32, apply: u32) callconv(cc) HRESULT {
    return setSource(src(self), "vel", vec(x, y, z) orelse return ds.DSERR_INVALIDPARAM, apply);
}

pub const buffer_vtbl = ds.vtable(.{
    buffer.ifcQuery("b3d"), buffer.ifcAddRef("b3d"), buffer.ifcRelease("b3d"),
    BGetAllParameters,      BGetConeAngles,          BGetConeOrientation,
    BGetConeOutsideVolume,  BGetMaxDistance,         BGetMinDistance,
    BGetMode,               BGetPosition,            BGetVelocity,
    BSetAllParameters,      BSetConeAngles,          BSetConeOrientation,
    BSetConeOutsideVolume,  BSetMaxDistance,         BSetMinDistance,
    BSetMode,               BSetPosition,            BSetVelocity,
});

// IDIRECTSOUND3DLISTENER (the primary buffer's)

fn LGetAllParameters(_: *Ifc, out: ?*t.DS3DLISTENER) callconv(cc) HRESULT {
    const o = out orelse return ds.DSERR_INVALIDPARAM;
    if (o.dwSize != @sizeOf(t.DS3DLISTENER)) return ds.DSERR_INVALIDPARAM;
    const l = listener_next;
    o.* = .{ .dwSize = @sizeOf(t.DS3DLISTENER), .vPosition = l.pos, .vVelocity = l.vel, .flDistanceFactor = l.distance, .flRolloffFactor = l.rolloff, .flDopplerFactor = l.doppler, .vOrientFront = l.front, .vOrientTop = l.top };
    return ds.DS_OK;
}

fn LGetDistanceFactor(_: *Ifc, out: ?*f32) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = listener_next.distance;
    return ds.DS_OK;
}

fn LGetDopplerFactor(_: *Ifc, out: ?*f32) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = listener_next.doppler;
    return ds.DS_OK;
}

fn LGetOrientation(_: *Ifc, front: ?*V, top: ?*V) callconv(cc) HRESULT {
    const f = front orelse return ds.DSERR_INVALIDPARAM;
    const u = top orelse return ds.DSERR_INVALIDPARAM;
    f.* = listener_next.front;
    u.* = listener_next.top;
    return ds.DS_OK;
}

fn LGetPosition(_: *Ifc, out: ?*V) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = listener_next.pos;
    return ds.DS_OK;
}

fn LGetRolloffFactor(_: *Ifc, out: ?*f32) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = listener_next.rolloff;
    return ds.DS_OK;
}

fn LGetVelocity(_: *Ifc, out: ?*V) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = listener_next.vel;
    return ds.DS_OK;
}

fn factor(v: f32) bool {
    return v >= 0 and v <= 10;
}

fn LSetAllParameters(_: *Ifc, in: ?*const t.DS3DLISTENER, apply: u32) callconv(cc) HRESULT {
    const p = in orelse return ds.DSERR_INVALIDPARAM;
    if (p.dwSize != @sizeOf(t.DS3DLISTENER) or apply > DS3D_DEFERRED) return ds.DSERR_INVALIDPARAM;
    if (!(p.flDistanceFactor > 0) or !factor(p.flRolloffFactor) or !factor(p.flDopplerFactor)) return ds.DSERR_INVALIDPARAM;
    const l = Listener{ .pos = p.vPosition, .vel = p.vVelocity, .distance = p.flDistanceFactor, .rolloff = p.flRolloffFactor, .doppler = p.flDopplerFactor, .front = p.vOrientFront, .top = p.vOrientTop };
    mixer.lock.take();
    listener_next = l;
    if (apply == DS3D_IMMEDIATE) listener = l;
    mixer.lock.give();
    return ds.DS_OK;
}

fn LSetDistanceFactor(_: *Ifc, v: f32, apply: u32) callconv(cc) HRESULT {
    if (!(v > 0) or bad(v)) return ds.DSERR_INVALIDPARAM;
    return setListener("distance", v, apply);
}

fn LSetDopplerFactor(_: *Ifc, v: f32, apply: u32) callconv(cc) HRESULT {
    if (!factor(v)) return ds.DSERR_INVALIDPARAM;
    return setListener("doppler", v, apply);
}

fn LSetOrientation(_: *Ifc, fx: f32, fy: f32, fz: f32, tx: f32, ty: f32, tz: f32, apply: u32) callconv(cc) HRESULT {
    const f = vec(fx, fy, fz) orelse return ds.DSERR_INVALIDPARAM;
    const u = vec(tx, ty, tz) orelse return ds.DSERR_INVALIDPARAM;
    if (len(f) == 0 or len(u) == 0 or apply > DS3D_DEFERRED) return ds.DSERR_INVALIDPARAM;
    mixer.lock.take();
    listener_next.front = f;
    listener_next.top = u;
    if (apply == DS3D_IMMEDIATE) {
        listener.front = f;
        listener.top = u;
    }
    mixer.lock.give();
    return ds.DS_OK;
}

fn LSetPosition(_: *Ifc, x: f32, y: f32, z: f32, apply: u32) callconv(cc) HRESULT {
    return setListener("pos", vec(x, y, z) orelse return ds.DSERR_INVALIDPARAM, apply);
}

fn LSetRolloffFactor(_: *Ifc, v: f32, apply: u32) callconv(cc) HRESULT {
    if (!factor(v)) return ds.DSERR_INVALIDPARAM;
    return setListener("rolloff", v, apply);
}

fn LSetVelocity(_: *Ifc, x: f32, y: f32, z: f32, apply: u32) callconv(cc) HRESULT {
    return setListener("vel", vec(x, y, z) orelse return ds.DSERR_INVALIDPARAM, apply);
}

// Every deferred setting, the listener's and the buffers'
fn LCommitDeferredSettings(_: *Ifc) callconv(cc) HRESULT {
    mixer.lock.take();
    listener = listener_next;
    for (mixer.buffers.items) |b| b.s3d = b.s3d_next;
    mixer.lock.give();
    return ds.DS_OK;
}

pub const listener_vtbl = ds.vtable(.{
    buffer.ifcQuery("listener"), buffer.ifcAddRef("listener"), buffer.ifcRelease("listener"),
    LGetAllParameters,           LGetDistanceFactor,           LGetDopplerFactor,
    LGetOrientation,             LGetPosition,                 LGetRolloffFactor,
    LGetVelocity,                LSetAllParameters,            LSetDistanceFactor,
    LSetDopplerFactor,           LSetOrientation,              LSetPosition,
    LSetRolloffFactor,           LSetVelocity,                 LCommitDeferredSettings,
});
