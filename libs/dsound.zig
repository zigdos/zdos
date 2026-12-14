// DSOUND.ZDL: DirectSound's buffers mixed into ZDOS's sound by a
// thread, the primary buffer (written directly at
// DSSCL_WRITEPRIMARY), 3D sound, position notifications.
// No capture, effects (DMOs) or hardware buffers: software mixing,
// as Windows' since Vista. Without a sound card (or while another
// program has it) the mixer runs silent on the clock, cursors and
// notifications going on. One copy per program.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
pub const t = zdos.dsound_api;
const Api = t.Api;
const buffer = @import("dsound/buffer.zig");
const mixer = @import("dsound/mixer.zig");

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("dsound/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

pub const cc = w.cc;
pub const GUID = zdos.ole_api.GUID;
pub const HRESULT = i32;
pub const a = zdos.allocator;
const P = ?*anyopaque;

pub const zdos_library: Api = blk: {
    var tb: Api = undefined;
    tb.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| @field(tb, f.name) = &@field(@This(), f.name);
    break :blk tb;
};

// RESULTS: DirectSound's numbers

pub fn hr(x: u32) HRESULT {
    return @bitCast(x);
}

pub const DS_OK = 0;
pub const S_FALSE = w.S_FALSE;
pub const DS_CERTIFIED = 0;
pub const E_NOTIMPL = w.E_NOTIMPL;
pub const E_NOINTERFACE = w.E_NOINTERFACE;
pub const E_POINTER = w.E_POINTER;
pub const E_OUTOFMEMORY = w.E_OUTOFMEMORY;
pub const E_PROP_SET_UNSUPPORTED = hr(0x80070492);
pub const CLASS_E_NOAGGREGATION = w.CLASS_E_NOAGGREGATION;
pub const CLASS_E_CLASSNOTAVAILABLE = w.CLASS_E_CLASSNOTAVAILABLE;
pub const DSERR_INVALIDPARAM = hr(0x80070057);
pub const DSERR_GENERIC = hr(0x80004005);
pub const DSERR_ALLOCATED = hr(0x8878000A);
pub const DSERR_CONTROLUNAVAIL = hr(0x8878001E);
pub const DSERR_INVALIDCALL = hr(0x88780032);
pub const DSERR_PRIOLEVELNEEDED = hr(0x88780046);
pub const DSERR_BADFORMAT = hr(0x88780064);
pub const DSERR_NODRIVER = hr(0x88780078);
pub const DSERR_ALREADYINITIALIZED = hr(0x88780082);
pub const DSERR_BUFFERLOST = hr(0x88780096);
pub const DSERR_UNINITIALIZED = hr(0x887800AA);
pub const DSERR_FXUNAVAILABLE = hr(0x887800DC);
pub const DSERR_OBJECTNOTFOUND = hr(0x88781161);

// FLAGS

pub const DSSCL_NORMAL = 1;
pub const DSSCL_PRIORITY = 2;
pub const DSSCL_EXCLUSIVE = 3;
pub const DSSCL_WRITEPRIMARY = 4;

pub const DSBCAPS_PRIMARYBUFFER = 0x1;
pub const DSBCAPS_STATIC = 0x2;
pub const DSBCAPS_LOCHARDWARE = 0x4;
pub const DSBCAPS_LOCSOFTWARE = 0x8;
pub const DSBCAPS_CTRL3D = 0x10;
pub const DSBCAPS_CTRLFREQUENCY = 0x20;
pub const DSBCAPS_CTRLPAN = 0x40;
pub const DSBCAPS_CTRLVOLUME = 0x80;
pub const DSBCAPS_CTRLPOSITIONNOTIFY = 0x100;
pub const DSBCAPS_CTRLFX = 0x200;
pub const DSBCAPS_MUTE3DATMAXDISTANCE = 0x20000;
pub const DSBCAPS_LOCDEFER = 0x40000;

pub const DSCAPS_PRIMARYMONO = 0x1;
pub const DSCAPS_PRIMARYSTEREO = 0x2;
pub const DSCAPS_PRIMARY8BIT = 0x4;
pub const DSCAPS_PRIMARY16BIT = 0x8;
pub const DSCAPS_CONTINUOUSRATE = 0x10;
pub const DSCAPS_CERTIFIED = 0x40;
pub const DSCAPS_SECONDARYMONO = 0x100;
pub const DSCAPS_SECONDARYSTEREO = 0x200;
pub const DSCAPS_SECONDARY8BIT = 0x400;
pub const DSCAPS_SECONDARY16BIT = 0x800;

pub const DSBFREQUENCY_MIN = 100;
pub const DSBFREQUENCY_MAX = 200000;

// GUIDS

const guid = w.guid;

const tail_ds = [8]u8{ 0xA5, 0x21, 0x00, 0x20, 0xAF, 0x0B, 0xE5, 0x60 };
const tail_dsc = [8]u8{ 0xAF, 0x08, 0x00, 0xA0, 0xC9, 0x25, 0xCD, 0x16 };
const tail_ole = [8]u8{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 };
const tail_dev = [8]u8{ 0xAA, 0xF1, 0x4D, 0xDA, 0x8F, 0x2B, 0x5C, 0x03 };

pub const IID_IUnknown = guid(0, 0, 0, tail_ole);
pub const IID_IClassFactory = guid(1, 0, 0, tail_ole);
pub const IID_IDirectSound = guid(0x279AFA83, 0x4981, 0x11CE, tail_ds);
pub const IID_IDirectSound8 = guid(0xC50A7E93, 0xF395, 0x4834, .{ 0x9E, 0xF6, 0x7F, 0xA9, 0x9D, 0xE5, 0x09, 0x66 });
pub const IID_IDirectSoundBuffer = guid(0x279AFA85, 0x4981, 0x11CE, tail_ds);
pub const IID_IDirectSoundBuffer8 = guid(0x6825A449, 0x7524, 0x4D82, .{ 0x92, 0x0F, 0x50, 0xE3, 0x6A, 0xB3, 0xAB, 0x1E });
pub const IID_IDirectSound3DListener = guid(0x279AFA84, 0x4981, 0x11CE, tail_ds);
pub const IID_IDirectSound3DBuffer = guid(0x279AFA86, 0x4981, 0x11CE, tail_ds);
pub const IID_IDirectSoundNotify = guid(0xB0210783, 0x89CD, 0x11D0, tail_dsc);
pub const IID_IKsPropertySet = guid(0x31EFAC30, 0x515C, 0x11D0, .{ 0xA9, 0xAA, 0x00, 0xAA, 0x00, 0x61, 0xBE, 0x93 });
pub const CLSID_DirectSound = guid(0x47D4D946, 0x62E8, 0x11CF, .{ 0x93, 0xBC, 0x44, 0x45, 0x53, 0x54, 0x00, 0x00 });
pub const CLSID_DirectSound8 = guid(0x3901CC3F, 0x84B5, 0x4FA4, .{ 0xBA, 0x35, 0xAA, 0x81, 0x72, 0xB8, 0xA0, 0x9B });
const DSDEVID_DefaultPlayback = guid(0xDEF00000, 0x9C6D, 0x47ED, tail_dev);
const DSDEVID_DefaultCapture = guid(0xDEF00001, 0x9C6D, 0x47ED, tail_dev);
const DSDEVID_DefaultVoicePlayback = guid(0xDEF00002, 0x9C6D, 0x47ED, tail_dev);
const DSDEVID_DefaultVoiceCapture = guid(0xDEF00003, 0x9C6D, 0x47ED, tail_dev);
// ZDOS's one device ("ZDOS" first):
const device_id = guid(0x5A444F53, 0x534E, 0x4400, .{ 0x80, 0x00, 0x5A, 0x44, 0x4F, 0x53, 0x00, 0x01 });

pub fn eq(x: *align(1) const GUID, y: GUID) bool {
    return std.meta.eql(x.*, y);
}

// SHARED

var kernel: ?*const zdos.kernel_api.Api = null;

pub fn K() *const zdos.kernel_api.Api {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch @panic("KERNEL.ZDL");
    return kernel.?;
}

// Held while the mixer mixes a block (microseconds) and for
// changes to what it reads
pub const Lock = struct {
    v: std.atomic.Value(u32) = .init(0),

    pub fn take(l: *Lock) void {
        while (l.v.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) K().Sleep(0);
    }

    pub fn give(l: *Lock) void {
        l.v.store(0, .release);
    }
};

// Devices and buffers alive (DllCanUnloadNow)
pub var objects: std.atomic.Value(u32) = .init(0);

// A COM interface: its methods' table first
pub const Ifc = extern struct { vtbl: [*]const *const anyopaque };

// A methods' table from functions, in order
pub fn vtable(comptime fns: anytype) [fns.len]*const anyopaque {
    var v: [fns.len]*const anyopaque = undefined;
    inline for (fns, 0..) |f, i| v[i] = @ptrCast(&f);
    return v;
}

// A sample format (WAVEFORMATEX's): 1-2 channels, PCM 8, 16, 24,
// 32 bits or float; WAVE_FORMAT_EXTENSIBLE's too
pub const Kind = enum { u8, s16, s24, s32, f32 };

pub const Format = struct {
    rate: u32,
    channels: u32,
    kind: Kind,

    pub fn bytes(f: Format) u32 {
        return switch (f.kind) {
            .u8 => 1,
            .s16 => 2,
            .s24 => 3,
            .s32, .f32 => 4,
        };
    }

    pub fn frame(f: Format) u32 {
        return f.channels * f.bytes();
    }
};

pub const default_format = Format{ .rate = 44100, .channels = 2, .kind = .s16 };

pub fn formatOf(p: [*]const u8) ?Format {
    var tag = std.mem.readInt(u16, p[0..2], .little);
    const ch = std.mem.readInt(u16, p[2..4], .little);
    const rate = std.mem.readInt(u32, p[4..8], .little);
    const block = std.mem.readInt(u16, p[12..14], .little);
    const bits = std.mem.readInt(u16, p[14..16], .little);
    if (tag == 0xFFFE) {
        if (std.mem.readInt(u16, p[16..18], .little) < 22) return null;
        // the subformat GUID's first word: 1 PCM, 3 float:
        tag = std.mem.readInt(u16, p[24..26], .little);
    }
    if (ch < 1 or ch > 2 or rate < DSBFREQUENCY_MIN or rate > DSBFREQUENCY_MAX) return null;
    if (block != ch * bits / 8) return null;
    const kind: Kind = switch (tag) {
        1 => switch (bits) {
            8 => .u8,
            16 => .s16,
            24 => .s24,
            32 => .s32,
            else => return null,
        },
        3 => if (bits == 32) .f32 else return null,
        else => return null,
    };
    return .{ .rate = rate, .channels = ch, .kind = kind };
}

// A format's WAVEFORMATEX bytes as kept: PCM's without extra bytes
pub fn formatBytes(p: [*]const u8, out: *[40]u8) u32 {
    const tag = std.mem.readInt(u16, p[0..2], .little);
    @memset(out, 0);
    if (tag == 1) {
        @memcpy(out[0..16], p[0..16]);
        return 18;
    }
    const n = @min(18 + @as(u32, std.mem.readInt(u16, p[16..18], .little)), 40);
    @memcpy(out[0..n], p[0..n]);
    return n;
}

// THE DEVICE (IDirectSound, IDirectSound8)

const Device = struct {
    ifc: Ifc = .{ .vtbl = &device_vtbl },
    refs: std.atomic.Value(u32) = .init(1),
    ds8: bool,
    // DirectSoundCreate's; CoCreateInstance's after Initialize:
    ready: bool,
    level: u32 = 0,
};

fn dev(p: *Ifc) *Device {
    return @fieldParentPtr("ifc", p);
}

var speakers: u32 = 0x00140004; // DSSPEAKER_STEREO, GEOMETRY_WIDE

fn devQueryInterface(self: *Ifc, iid: ?*align(1) const GUID, out: ?*P) callconv(cc) HRESULT {
    const o = out orelse return E_POINTER;
    o.* = null;
    const id = iid orelse return E_POINTER;
    const d = dev(self);
    if (!eq(id, IID_IUnknown) and !eq(id, IID_IDirectSound) and !(d.ds8 and eq(id, IID_IDirectSound8))) return E_NOINTERFACE;
    _ = devAddRef(self);
    o.* = self;
    return DS_OK;
}

fn devAddRef(self: *Ifc) callconv(cc) u32 {
    return dev(self).refs.fetchAdd(1, .monotonic) + 1;
}

// The last reference: its buffers stop (they live on until
// released)
fn devRelease(self: *Ifc) callconv(cc) u32 {
    const d = dev(self);
    const n = d.refs.fetchSub(1, .acq_rel) - 1;
    if (n != 0) return n;
    if (d.ready) mixer.detach(@intFromPtr(d), d.level);
    a.destroy(d);
    _ = objects.fetchSub(1, .monotonic);
    return 0;
}

fn devCreateSoundBuffer(self: *Ifc, desc: ?*align(1) const t.DSBUFFERDESC, out: ?*P, outer: P) callconv(cc) HRESULT {
    const o = out orelse return DSERR_INVALIDPARAM;
    o.* = null;
    const d = dev(self);
    if (!d.ready) return DSERR_UNINITIALIZED;
    if (outer != null) return CLASS_E_NOAGGREGATION;
    return buffer.create(@intFromPtr(d), d.ds8, desc orelse return DSERR_INVALIDPARAM, o);
}

fn devGetCaps(self: *Ifc, caps: ?*t.DSCAPS) callconv(cc) HRESULT {
    if (!dev(self).ready) return DSERR_UNINITIALIZED;
    const c = caps orelse return DSERR_INVALIDPARAM;
    if (c.dwSize != @sizeOf(t.DSCAPS)) return DSERR_INVALIDPARAM;
    c.* = std.mem.zeroes(t.DSCAPS);
    c.dwSize = @sizeOf(t.DSCAPS);
    c.dwFlags = DSCAPS_PRIMARYMONO | DSCAPS_PRIMARYSTEREO | DSCAPS_PRIMARY8BIT | DSCAPS_PRIMARY16BIT |
        DSCAPS_CONTINUOUSRATE | DSCAPS_CERTIFIED | DSCAPS_SECONDARYMONO | DSCAPS_SECONDARYSTEREO |
        DSCAPS_SECONDARY8BIT | DSCAPS_SECONDARY16BIT;
    c.dwMinSecondarySampleRate = DSBFREQUENCY_MIN;
    c.dwMaxSecondarySampleRate = DSBFREQUENCY_MAX;
    c.dwPrimaryBuffers = 1;
    return DS_OK;
}

fn devDuplicateSoundBuffer(self: *Ifc, src: ?*Ifc, out: ?*P) callconv(cc) HRESULT {
    const o = out orelse return DSERR_INVALIDPARAM;
    o.* = null;
    const d = dev(self);
    if (!d.ready) return DSERR_UNINITIALIZED;
    return buffer.duplicate(@intFromPtr(d), src orelse return DSERR_INVALIDPARAM, o);
}

// Any window (or none): focus doesn't mute here
fn devSetCooperativeLevel(self: *Ifc, _: w.HWND, level: u32) callconv(cc) HRESULT {
    const d = dev(self);
    if (!d.ready) return DSERR_UNINITIALIZED;
    if (level < DSSCL_NORMAL or level > DSSCL_WRITEPRIMARY) return DSERR_INVALIDPARAM;
    mixer.setLevel(d.level, level);
    d.level = level;
    return DS_OK;
}

fn devCompact(self: *Ifc) callconv(cc) HRESULT {
    const d = dev(self);
    if (!d.ready) return DSERR_UNINITIALIZED;
    return if (d.level < DSSCL_PRIORITY) DSERR_PRIOLEVELNEEDED else DS_OK;
}

fn devGetSpeakerConfig(self: *Ifc, out: ?*u32) callconv(cc) HRESULT {
    if (!dev(self).ready) return DSERR_UNINITIALIZED;
    (out orelse return DSERR_INVALIDPARAM).* = speakers;
    return DS_OK;
}

fn devSetSpeakerConfig(self: *Ifc, c: u32) callconv(cc) HRESULT {
    if (!dev(self).ready) return DSERR_UNINITIALIZED;
    if (c & 0xFF == 0 or c & 0xFF > 8) return DSERR_INVALIDPARAM;
    speakers = c;
    return DS_OK;
}

fn devInitialize(self: *Ifc, id: ?*align(1) const GUID) callconv(cc) HRESULT {
    const d = dev(self);
    if (d.ready) return DSERR_ALREADYINITIALIZED;
    if (!playback(id)) return DSERR_NODRIVER;
    if (!mixer.attach()) return DSERR_GENERIC;
    d.ready = true;
    return DS_OK;
}

fn devVerifyCertification(self: *Ifc, out: ?*u32) callconv(cc) HRESULT {
    if (!dev(self).ready) return DSERR_UNINITIALIZED;
    (out orelse return DSERR_INVALIDPARAM).* = DS_CERTIFIED;
    return DS_OK;
}

const device_vtbl = vtable(.{
    devQueryInterface,     devAddRef,              devRelease,
    devCreateSoundBuffer,  devGetCaps,             devDuplicateSoundBuffer,
    devSetCooperativeLevel, devCompact,            devGetSpeakerConfig,
    devSetSpeakerConfig,   devInitialize,          devVerifyCertification,
});

// The default devices' and ZDOS's
fn playback(id: ?*align(1) const GUID) bool {
    const g = id orelse return true;
    return eq(g, std.mem.zeroes(GUID)) or eq(g, DSDEVID_DefaultPlayback) or
        eq(g, DSDEVID_DefaultVoicePlayback) or eq(g, device_id);
}

fn newDevice(ds8: bool, ready: bool) ?*Device {
    const d = a.create(Device) catch return null;
    d.* = .{ .ds8 = ds8, .ready = ready };
    _ = objects.fetchAdd(1, .monotonic);
    return d;
}

fn create(id: ?*align(1) const GUID, out: ?*P, outer: P, ds8: bool) HRESULT {
    const o = out orelse return DSERR_INVALIDPARAM;
    o.* = null;
    if (outer != null) return CLASS_E_NOAGGREGATION;
    if (!playback(id)) return DSERR_NODRIVER;
    if (!mixer.attach()) return DSERR_GENERIC;
    const d = newDevice(ds8, true) orelse {
        mixer.detach(0, 0);
        return E_OUTOFMEMORY;
    };
    o.* = &d.ifc;
    return DS_OK;
}

// EXPORTS

fn DirectSoundCreate(id: ?*const GUID, out: ?*P, outer: P) callconv(cc) HRESULT {
    return create(id, out, outer, false);
}

fn DirectSoundCreate8(id: ?*const GUID, out: ?*P, outer: P) callconv(cc) HRESULT {
    return create(id, out, outer, true);
}

const name_a = "ZDOS sound";
const primary_a = "Primary Sound Driver";
const name_w = std.unicode.utf8ToUtf16LeStringLiteral(name_a);
const primary_w = std.unicode.utf8ToUtf16LeStringLiteral(primary_a);

// The primary driver (no GUID), then the device, as Windows tells
fn DirectSoundEnumerateA(cb: t.ENUMA, ctx: P) callconv(cc) HRESULT {
    const f = cb orelse return DSERR_INVALIDPARAM;
    if (f(null, primary_a, "", ctx) == 0) return DS_OK;
    _ = f(&device_id, name_a, "", ctx);
    return DS_OK;
}

fn DirectSoundEnumerateW(cb: t.ENUMW, ctx: P) callconv(cc) HRESULT {
    const f = cb orelse return DSERR_INVALIDPARAM;
    const empty = [_:0]u16{};
    if (f(null, primary_w, &empty, ctx) == 0) return DS_OK;
    _ = f(&device_id, name_w, &empty, ctx);
    return DS_OK;
}

// CAPTURE: no device

fn DirectSoundCaptureCreate(_: ?*const GUID, out: ?*P, _: P) callconv(cc) HRESULT {
    (out orelse return DSERR_INVALIDPARAM).* = null;
    return DSERR_NODRIVER;
}

fn DirectSoundCaptureCreate8(id: ?*const GUID, out: ?*P, outer: P) callconv(cc) HRESULT {
    return DirectSoundCaptureCreate(id, out, outer);
}

fn DirectSoundCaptureEnumerateA(cb: t.ENUMA, _: P) callconv(cc) HRESULT {
    return if (cb == null) DSERR_INVALIDPARAM else DS_OK;
}

fn DirectSoundCaptureEnumerateW(cb: t.ENUMW, _: P) callconv(cc) HRESULT {
    return if (cb == null) DSERR_INVALIDPARAM else DS_OK;
}

fn DirectSoundFullDuplexCreate(_: ?*const GUID, _: ?*const GUID, _: P, _: P, _: w.HWND, _: u32, fd: ?*P, cap: ?*P, play: ?*P, _: P) callconv(cc) HRESULT {
    inline for (.{ fd, cap, play }) |p| if (p) |x| {
        x.* = null;
    };
    return DSERR_NODRIVER;
}

fn GetDeviceID(src: ?*const GUID, dst: ?*GUID) callconv(cc) HRESULT {
    const d = dst orelse return DSERR_INVALIDPARAM;
    if (src) |s| if (eq(s, DSDEVID_DefaultCapture) or eq(s, DSDEVID_DefaultVoiceCapture)) return DSERR_NODRIVER;
    if (!playback(src)) return DSERR_NODRIVER;
    d.* = device_id;
    return DS_OK;
}

fn DllCanUnloadNow() callconv(cc) HRESULT {
    return if (objects.load(.monotonic) == 0) DS_OK else S_FALSE;
}

// THE CLASSES (CoCreateInstance's): uninitialized devices

const Factory = extern struct { ifc: Ifc = .{ .vtbl = &factory_vtbl }, ds8: bool };

var factories = [2]Factory{ .{ .ds8 = false }, .{ .ds8 = true } };

fn facQueryInterface(self: *Ifc, iid: ?*align(1) const GUID, out: ?*P) callconv(cc) HRESULT {
    const o = out orelse return E_POINTER;
    o.* = null;
    const id = iid orelse return E_POINTER;
    if (!eq(id, IID_IUnknown) and !eq(id, IID_IClassFactory)) return E_NOINTERFACE;
    o.* = self;
    return DS_OK;
}

fn facAddRef(_: *Ifc) callconv(cc) u32 {
    return 2;
}

fn facRelease(_: *Ifc) callconv(cc) u32 {
    return 1;
}

fn facCreateInstance(self: *Ifc, outer: P, iid: ?*align(1) const GUID, out: ?*P) callconv(cc) HRESULT {
    const o = out orelse return E_POINTER;
    o.* = null;
    if (outer != null) return CLASS_E_NOAGGREGATION;
    const f: *Factory = @fieldParentPtr("ifc", self);
    const d = newDevice(f.ds8, false) orelse return E_OUTOFMEMORY;
    const r = devQueryInterface(&d.ifc, iid, o);
    _ = devRelease(&d.ifc);
    return r;
}

fn facLockServer(_: *Ifc, _: w.BOOL) callconv(cc) HRESULT {
    return DS_OK;
}

const factory_vtbl = vtable(.{ facQueryInterface, facAddRef, facRelease, facCreateInstance, facLockServer });

fn DllGetClassObject(clsid: ?*const GUID, iid: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
    const o = out orelse return E_POINTER;
    o.* = null;
    const c = clsid orelse return E_POINTER;
    const f = if (eq(c, CLSID_DirectSound)) &factories[0] else if (eq(c, CLSID_DirectSound8)) &factories[1] else return CLASS_E_CLASSNOTAVAILABLE;
    return facQueryInterface(&f.ifc, iid, o);
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
