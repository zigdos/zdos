// BUFFERS: IDirectSoundBuffer and IDirectSoundBuffer8, with
// IDirectSoundNotify, IDirectSound3DBuffer and IKsPropertySet on the
// same object (one count); the primary buffer with
// IDirectSound3DListener, one per program. Duplicates share the samples.
const std = @import("std");
const ds = @import("../dsound.zig");
const mixer = @import("mixer.zig");
const space = @import("space.zig");
const t = ds.t;
const cc = ds.cc;
const a = ds.a;
const Ifc = ds.Ifc;
const GUID = ds.GUID;
const HRESULT = ds.HRESULT;
const P = ?*anyopaque;

pub const DSBPN_OFFSETSTOP: u32 = 0xFFFFFFFF;
const DSBPLAY_LOOPING = 1;
const DSBSTATUS_PLAYING = 1;
const DSBSTATUS_BUFFERLOST = 2;
const DSBSTATUS_LOOPING = 4;
const DSBLOCK_FROMWRITECURSOR = 1;
const DSBLOCK_ENTIREBUFFER = 2;
const DSBSIZE_MIN = 4;
const DSBSIZE_MAX = 0x0FFFFFFF;
const DSBVOLUME_MIN = -10000;
const DSBPAN_RIGHT = 10000;
const DSFXR_UNKNOWN = 5;

// The samples, shared by duplicates
const Data = struct { refs: u32 = 1, bytes: []u8 };

pub const Buffer = struct {
    main: Ifc = .{ .vtbl = &buffer_vtbl },
    notify: Ifc = .{ .vtbl = &notify_vtbl },
    b3d: Ifc = .{ .vtbl = &space.buffer_vtbl },
    ks: Ifc = .{ .vtbl = &ks_vtbl },
    listener: Ifc = .{ .vtbl = &space.listener_vtbl },
    refs: std.atomic.Value(u32) = .init(1),
    // the device's (0: gone):
    owner: usize = 0,
    is_primary: bool = false,
    ds8: bool = false,
    flags: u32 = 0,
    data: ?*Data = null,
    fmt: ds.Format = ds.default_format,
    wfx: [40]u8 = @splat(0),
    wfx_len: u32 = 0,
    volume: i32 = 0,
    pan: i32 = 0,
    freq: u32 = 0, // 0: the format's
    playing: bool = false,
    looping: bool = false,
    // played once, mixed out, not yet heard out:
    ending: bool = false,
    end_out: u64 = 0,
    // the mixer's read position, frames 32.32; its step:
    pos: u64 = 0,
    step: u64 = 1 << 32,
    // 32.32 frames mixed since Play or a new position:
    consumed: u64 = 0,
    last: u32 = 0, // the play cursor notifications last saw
    notifies: []t.DSBPOSITIONNOTIFY = &.{},
    s3d: space.Source = .{},
    s3d_next: space.Source = .{},

    pub fn bytes(b: *const Buffer) [*]u8 {
        return if (b.data) |d| d.bytes.ptr else undefined;
    }

    pub fn size(b: *const Buffer) u32 {
        return if (b.data) |d| @intCast(d.bytes.len) else 0;
    }

    pub fn frames(b: *const Buffer) u64 {
        return b.size() / b.fmt.frame();
    }

    pub fn hz(b: *const Buffer) u32 {
        return if (b.freq != 0) b.freq else b.fmt.rate;
    }

    // Secondaries are lost while a program writes the primary
    fn lost(b: *const Buffer) bool {
        return !b.is_primary and mixer.write_primary > 0;
    }
};

pub var primary: Buffer = .{ .is_primary = true, .refs = .init(0) };

fn of(comptime field: []const u8, p: *Ifc) *Buffer {
    return @fieldParentPtr(field, p);
}

// The primary buffer's samples: 16 blocks of the output (lock held)
pub fn primaryData() bool {
    const n = mixer.block() * 16 * primary.fmt.frame();
    if (primary.data) |d| {
        if (d.bytes.len == n) return true;
        a.free(d.bytes);
        a.destroy(d);
        primary.data = null;
    }
    const d = a.create(Data) catch return false;
    d.* = .{ .bytes = a.alloc(u8, n) catch {
        a.destroy(d);
        return false;
    } };
    @memset(d.bytes, if (primary.fmt.kind == .u8) 0x80 else 0);
    primary.data = d;
    primary.pos = 0;
    primary.consumed = 0;
    primary.wfx_len = wfxOf(primary.fmt, &primary.wfx);
    return true;
}

// A WAVEFORMATEX for a format (PCM's or float's)
fn wfxOf(f: ds.Format, o: *[40]u8) u32 {
    @memset(o, 0);
    std.mem.writeInt(u16, o[0..2], if (f.kind == .f32) 3 else 1, .little);
    std.mem.writeInt(u16, o[2..4], @intCast(f.channels), .little);
    std.mem.writeInt(u32, o[4..8], f.rate, .little);
    std.mem.writeInt(u32, o[8..12], f.rate * f.frame(), .little);
    std.mem.writeInt(u16, o[12..14], @intCast(f.frame()), .little);
    std.mem.writeInt(u16, o[14..16], @intCast(f.bytes() * 8), .little);
    return 18;
}

// CREATING

pub fn create(owner: usize, ds8: bool, d: *align(1) const t.DSBUFFERDESC, out: *P) HRESULT {
    if (d.dwSize != @sizeOf(t.DSBUFFERDESC) and d.dwSize != t.DSBUFFERDESC1_SIZE) return ds.DSERR_INVALIDPARAM;
    const flags = d.dwFlags;
    if (flags & ds.DSBCAPS_PRIMARYBUFFER != 0) {
        if (d.dwBufferBytes != 0 or d.lpwfxFormat != null) return ds.DSERR_INVALIDPARAM;
        if (flags & (ds.DSBCAPS_CTRLFREQUENCY | ds.DSBCAPS_CTRLFX | ds.DSBCAPS_CTRLPOSITIONNOTIFY) != 0) return ds.DSERR_INVALIDPARAM;
        mixer.lock.take();
        primary.flags = flags;
        primary.ds8 = ds8;
        mixer.lock.give();
        _ = primary.refs.fetchAdd(1, .monotonic);
        out.* = &primary.main;
        return ds.DS_OK;
    }
    const wf = d.lpwfxFormat orelse return ds.DSERR_INVALIDPARAM;
    const f = ds.formatOf(wf) orelse return ds.DSERR_BADFORMAT;
    if (d.dwBufferBytes < DSBSIZE_MIN or d.dwBufferBytes > DSBSIZE_MAX) return ds.DSERR_INVALIDPARAM;
    if (ds8 and flags & ds.DSBCAPS_CTRL3D != 0 and (f.channels != 1 or flags & ds.DSBCAPS_CTRLPAN != 0)) return ds.DSERR_INVALIDPARAM;
    const data = a.create(Data) catch return ds.E_OUTOFMEMORY;
    data.* = .{ .bytes = a.alloc(u8, d.dwBufferBytes) catch {
        a.destroy(data);
        return ds.E_OUTOFMEMORY;
    } };
    @memset(data.bytes, if (f.kind == .u8) 0x80 else 0);
    const b = a.create(Buffer) catch {
        a.free(data.bytes);
        a.destroy(data);
        return ds.E_OUTOFMEMORY;
    };
    b.* = .{ .owner = owner, .ds8 = ds8, .flags = flags, .data = data, .fmt = f };
    b.wfx_len = ds.formatBytes(wf, &b.wfx);
    if (!enlist(b)) return ds.E_OUTOFMEMORY;
    out.* = &b.main;
    return ds.DS_OK;
}

fn enlist(b: *Buffer) bool {
    mixer.lock.take();
    const ok = if (mixer.buffers.append(a, b)) true else |_| false;
    mixer.lock.give();
    if (!ok) {
        drop(b);
        return false;
    }
    _ = ds.objects.fetchAdd(1, .monotonic);
    return true;
}

fn drop(b: *Buffer) void {
    if (b.data) |d| {
        if (@atomicRmw(u32, &d.refs, .Sub, 1, .acq_rel) == 1) {
            a.free(d.bytes);
            a.destroy(d);
        }
    }
    if (b.notifies.len > 0) a.free(b.notifies);
    a.destroy(b);
}

pub fn duplicate(owner: usize, src: *Ifc, out: *P) HRESULT {
    if (@intFromPtr(src.vtbl) != @intFromPtr(&buffer_vtbl)) return ds.DSERR_INVALIDPARAM;
    const s = of("main", src);
    if (s.is_primary) return ds.DSERR_INVALIDPARAM;
    if (s.flags & ds.DSBCAPS_CTRLFX != 0) return ds.DSERR_INVALIDCALL;
    const b = a.create(Buffer) catch return ds.E_OUTOFMEMORY;
    mixer.lock.take();
    b.* = .{ .owner = owner, .ds8 = s.ds8, .flags = s.flags, .data = s.data, .fmt = s.fmt, .wfx = s.wfx, .wfx_len = s.wfx_len, .volume = s.volume, .pan = s.pan, .freq = s.freq, .s3d = s.s3d, .s3d_next = s.s3d_next };
    _ = @atomicRmw(u32, &s.data.?.refs, .Add, 1, .monotonic);
    mixer.lock.give();
    if (!enlist(b)) return ds.E_OUTOFMEMORY;
    out.* = &b.main;
    return ds.DS_OK;
}

// IUNKNOWN (every interface's)

fn query(b: *Buffer, iid: ?*align(1) const GUID, out: ?*P) HRESULT {
    const o = out orelse return ds.E_POINTER;
    o.* = null;
    const id = iid orelse return ds.E_POINTER;
    const f = b.flags;
    const p: *Ifc = if (ds.eq(id, ds.IID_IUnknown) or ds.eq(id, ds.IID_IDirectSoundBuffer))
        &b.main
    else if (ds.eq(id, ds.IID_IDirectSoundBuffer8) and b.ds8 and !b.is_primary)
        &b.main
    else if (ds.eq(id, ds.IID_IDirectSoundNotify) and f & ds.DSBCAPS_CTRLPOSITIONNOTIFY != 0 and !b.is_primary)
        &b.notify
    else if (ds.eq(id, ds.IID_IDirectSound3DBuffer) and f & ds.DSBCAPS_CTRL3D != 0 and !b.is_primary)
        &b.b3d
    else if (ds.eq(id, ds.IID_IDirectSound3DListener) and f & ds.DSBCAPS_CTRL3D != 0 and b.is_primary)
        &b.listener
    else if (ds.eq(id, ds.IID_IKsPropertySet))
        &b.ks
    else
        return ds.E_NOINTERFACE;
    _ = b.refs.fetchAdd(1, .monotonic);
    o.* = p;
    return ds.DS_OK;
}

pub fn addRef(b: *Buffer) u32 {
    return b.refs.fetchAdd(1, .monotonic) + 1;
}

pub fn release(b: *Buffer) u32 {
    const n = b.refs.fetchSub(1, .acq_rel) - 1;
    if (n != 0 or b.is_primary) return n;
    mixer.lock.take();
    for (mixer.buffers.items, 0..) |x, i| if (x == b) {
        _ = mixer.buffers.swapRemove(i);
        break;
    };
    mixer.lock.give();
    drop(b);
    _ = ds.objects.fetchSub(1, .monotonic);
    return 0;
}

pub fn ifcQuery(comptime field: []const u8) fn (*Ifc, ?*align(1) const GUID, ?*P) callconv(cc) HRESULT {
    return struct {
        fn f(self: *Ifc, iid: ?*align(1) const GUID, out: ?*P) callconv(cc) HRESULT {
            return query(of(field, self), iid, out);
        }
    }.f;
}

pub fn ifcAddRef(comptime field: []const u8) fn (*Ifc) callconv(cc) u32 {
    return struct {
        fn f(self: *Ifc) callconv(cc) u32 {
            return addRef(of(field, self));
        }
    }.f;
}

pub fn ifcRelease(comptime field: []const u8) fn (*Ifc) callconv(cc) u32 {
    return struct {
        fn f(self: *Ifc) callconv(cc) u32 {
            return release(of(field, self));
        }
    }.f;
}

// IDIRECTSOUNDBUFFER

fn me(p: *Ifc) *Buffer {
    return of("main", p);
}

fn GetCaps(self: *Ifc, caps: ?*t.DSBCAPS) callconv(cc) HRESULT {
    const b = me(self);
    const c = caps orelse return ds.DSERR_INVALIDPARAM;
    if (c.dwSize != @sizeOf(t.DSBCAPS)) return ds.DSERR_INVALIDPARAM;
    // played in software, whatever was asked:
    c.dwFlags = (b.flags & ~@as(u32, ds.DSBCAPS_LOCHARDWARE)) | ds.DSBCAPS_LOCSOFTWARE;
    c.dwBufferBytes = b.size();
    c.dwUnlockTransferRate = 0;
    c.dwPlayCpuOverhead = 0;
    return ds.DS_OK;
}

fn GetCurrentPosition(self: *Ifc, play: ?*u32, write: ?*u32) callconv(cc) HRESULT {
    const b = me(self);
    mixer.lock.take();
    defer mixer.lock.give();
    const size = @max(b.size(), 1);
    if (play) |p| p.* = mixer.playCursor(b, mixer.queued()) % size;
    if (write) |x| x.* = mixer.writeCursor(b) % size;
    return ds.DS_OK;
}

fn GetFormat(self: *Ifc, wfx: ?[*]u8, size: u32, written: ?*u32) callconv(cc) HRESULT {
    const b = me(self);
    const o = wfx orelse {
        (written orelse return ds.DSERR_INVALIDPARAM).* = b.wfx_len;
        return ds.DS_OK;
    };
    const n = @min(size, b.wfx_len);
    @memcpy(o[0..n], b.wfx[0..n]);
    if (written) |x| x.* = n;
    return ds.DS_OK;
}

fn GetVolume(self: *Ifc, out: ?*i32) callconv(cc) HRESULT {
    const b = me(self);
    const o = out orelse return ds.DSERR_INVALIDPARAM;
    if (b.flags & ds.DSBCAPS_CTRLVOLUME == 0) return ds.DSERR_CONTROLUNAVAIL;
    o.* = b.volume;
    return ds.DS_OK;
}

fn GetPan(self: *Ifc, out: ?*i32) callconv(cc) HRESULT {
    const b = me(self);
    const o = out orelse return ds.DSERR_INVALIDPARAM;
    if (b.flags & ds.DSBCAPS_CTRLPAN == 0) return ds.DSERR_CONTROLUNAVAIL;
    o.* = b.pan;
    return ds.DS_OK;
}

fn GetFrequency(self: *Ifc, out: ?*u32) callconv(cc) HRESULT {
    const b = me(self);
    const o = out orelse return ds.DSERR_INVALIDPARAM;
    if (b.is_primary or b.flags & ds.DSBCAPS_CTRLFREQUENCY == 0) return ds.DSERR_CONTROLUNAVAIL;
    o.* = b.hz();
    return ds.DS_OK;
}

fn GetStatus(self: *Ifc, out: ?*u32) callconv(cc) HRESULT {
    const b = me(self);
    const o = out orelse return ds.DSERR_INVALIDPARAM;
    mixer.lock.take();
    defer mixer.lock.give();
    o.* = if (b.lost()) DSBSTATUS_BUFFERLOST else 0;
    if (b.playing) o.* |= DSBSTATUS_PLAYING | @as(u32, if (b.looping) DSBSTATUS_LOOPING else 0);
    return ds.DS_OK;
}

fn Initialize(_: *Ifc, _: P, _: ?*const t.DSBUFFERDESC) callconv(cc) HRESULT {
    return ds.DSERR_ALREADYINITIALIZED;
}

// The program's own memory: no copy; what the mixer has read is
// behind the write cursor
fn Lock(self: *Ifc, offset: u32, n: u32, p1: ?*?[*]u8, n1: ?*u32, p2: ?*?[*]u8, n2: ?*u32, flags: u32) callconv(cc) HRESULT {
    const b = me(self);
    const o1 = p1 orelse return ds.DSERR_INVALIDPARAM;
    const l1 = n1 orelse return ds.DSERR_INVALIDPARAM;
    if (b.is_primary and mixer.write_primary == 0) return ds.DSERR_PRIOLEVELNEEDED;
    if (b.lost()) return ds.DSERR_BUFFERLOST;
    const size = b.size();
    var off = offset;
    var len = n;
    if (flags & DSBLOCK_FROMWRITECURSOR != 0) {
        mixer.lock.take();
        off = mixer.writeCursor(b) % @max(size, 1);
        mixer.lock.give();
    }
    if (flags & DSBLOCK_ENTIREBUFFER != 0) len = size;
    if (off >= size or len == 0 or len > size) return ds.DSERR_INVALIDPARAM;
    const first = @min(len, size - off);
    o1.* = b.bytes() + off;
    l1.* = first;
    if (p2) |o2| {
        o2.* = if (len > first) b.bytes() else null;
        if (n2) |l2| l2.* = len - first;
    } else if (n2) |l2| l2.* = 0;
    return ds.DS_OK;
}

fn Play(self: *Ifc, r1: u32, _: u32, flags: u32) callconv(cc) HRESULT {
    const b = me(self);
    if (r1 != 0) return ds.DSERR_INVALIDPARAM;
    if (b.lost()) return ds.DSERR_BUFFERLOST;
    mixer.lock.take();
    if (!b.playing or b.ending) {
        if (b.ending) b.pos = 0;
        b.ending = false;
        b.consumed = 0;
        b.last = mixer.playCursor(b, mixer.queued());
    }
    b.looping = flags & DSBPLAY_LOOPING != 0 or b.is_primary;
    b.playing = true;
    mixer.lock.give();
    mixer.poke();
    return ds.DS_OK;
}

fn SetCurrentPosition(self: *Ifc, pos: u32) callconv(cc) HRESULT {
    const b = me(self);
    if (b.is_primary) return ds.DSERR_INVALIDCALL;
    if (pos >= b.size()) return ds.DSERR_INVALIDPARAM;
    mixer.lock.take();
    const f = pos / b.fmt.frame();
    b.pos = @as(u64, f) << 32;
    b.consumed = 0;
    b.ending = false;
    b.last = f * b.fmt.frame();
    mixer.lock.give();
    return ds.DS_OK;
}

// The primary buffer's: the output's format (PRIORITY's)
fn SetFormat(self: *Ifc, wfx: ?[*]const u8) callconv(cc) HRESULT {
    const b = me(self);
    if (!b.is_primary) return ds.DSERR_INVALIDCALL;
    const wf = wfx orelse return ds.DSERR_INVALIDPARAM;
    if (mixer.priority == 0) return ds.DSERR_PRIOLEVELNEEDED;
    const f = ds.formatOf(wf) orelse return ds.DSERR_BADFORMAT;
    mixer.lock.take();
    defer mixer.lock.give();
    const old = primary.fmt;
    primary.fmt = f;
    if (!primaryData()) {
        primary.fmt = old;
        _ = primaryData();
        return ds.E_OUTOFMEMORY;
    }
    mixer.reopen();
    return ds.DS_OK;
}

fn SetVolume(self: *Ifc, v: i32) callconv(cc) HRESULT {
    const b = me(self);
    if (b.flags & ds.DSBCAPS_CTRLVOLUME == 0) return ds.DSERR_CONTROLUNAVAIL;
    if (v < DSBVOLUME_MIN or v > 0) return ds.DSERR_INVALIDPARAM;
    b.volume = v;
    return ds.DS_OK;
}

fn SetPan(self: *Ifc, v: i32) callconv(cc) HRESULT {
    const b = me(self);
    if (b.flags & ds.DSBCAPS_CTRLPAN == 0) return ds.DSERR_CONTROLUNAVAIL;
    if (v < -DSBPAN_RIGHT or v > DSBPAN_RIGHT) return ds.DSERR_INVALIDPARAM;
    b.pan = v;
    return ds.DS_OK;
}

fn SetFrequency(self: *Ifc, v: u32) callconv(cc) HRESULT {
    const b = me(self);
    if (b.is_primary or b.flags & ds.DSBCAPS_CTRLFREQUENCY == 0) return ds.DSERR_CONTROLUNAVAIL;
    if (v != 0 and (v < ds.DSBFREQUENCY_MIN or v > ds.DSBFREQUENCY_MAX)) return ds.DSERR_INVALIDPARAM;
    b.freq = v;
    return ds.DS_OK;
}

fn Stop(self: *Ifc) callconv(cc) HRESULT {
    const b = me(self);
    mixer.lock.take();
    defer mixer.lock.give();
    if (!b.playing) return ds.DS_OK;
    if (!b.is_primary) {
        // where the ear is now:
        const cur = mixer.playCursor(b, mixer.queued());
        const f = cur / b.fmt.frame();
        b.pos = if (b.ending) 0 else @as(u64, f) << 32;
        b.last = if (b.ending) 0 else cur;
    }
    b.playing = false;
    b.ending = false;
    b.consumed = 0;
    mixer.stopped(b);
    return ds.DS_OK;
}

fn Unlock(_: *Ifc, _: P, _: u32, _: P, _: u32) callconv(cc) HRESULT {
    return ds.DS_OK;
}

fn Restore(self: *Ifc) callconv(cc) HRESULT {
    return if (me(self).lost()) ds.DSERR_BUFFERLOST else ds.DS_OK;
}

// No effects (DMOs): none can be set
fn SetFX(self: *Ifc, n: u32, _: P, results: ?[*]u32) callconv(cc) HRESULT {
    const b = me(self);
    if (b.flags & ds.DSBCAPS_CTRLFX == 0) return ds.DSERR_CONTROLUNAVAIL;
    if (b.playing) return ds.DSERR_INVALIDCALL;
    if (n == 0) return ds.DS_OK;
    if (results) |r| for (0..n) |i| {
        r[i] = DSFXR_UNKNOWN;
    };
    return ds.DSERR_FXUNAVAILABLE;
}

fn AcquireResources(self: *Ifc, _: u32, n: u32, results: ?[*]u32) callconv(cc) HRESULT {
    if (me(self).flags & ds.DSBCAPS_LOCDEFER == 0) return ds.DSERR_INVALIDCALL;
    if (results) |r| for (0..n) |i| {
        r[i] = DSFXR_UNKNOWN;
    };
    return ds.DS_OK;
}

fn GetObjectInPath(self: *Ifc, _: ?*const GUID, _: u32, _: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
    (out orelse return ds.DSERR_INVALIDPARAM).* = null;
    if (me(self).flags & ds.DSBCAPS_CTRLFX == 0) return ds.DSERR_CONTROLUNAVAIL;
    return ds.DSERR_OBJECTNOTFOUND;
}

const buffer_vtbl = ds.vtable(.{
    ifcQuery("main"),   ifcAddRef("main"),   ifcRelease("main"),
    GetCaps,            GetCurrentPosition,  GetFormat,
    GetVolume,          GetPan,              GetFrequency,
    GetStatus,          Initialize,          Lock,
    Play,               SetCurrentPosition,  SetFormat,
    SetVolume,          SetPan,              SetFrequency,
    Stop,               Unlock,              Restore,
    SetFX,              AcquireResources,    GetObjectInPath,
});

// IDIRECTSOUNDNOTIFY: events as the play cursor passes offsets

fn SetNotificationPositions(self: *Ifc, n: u32, list: ?[*]const t.DSBPOSITIONNOTIFY) callconv(cc) HRESULT {
    const b = of("notify", self);
    if (b.playing) return ds.DSERR_INVALIDCALL;
    var copy: []t.DSBPOSITIONNOTIFY = &.{};
    if (n > 0) {
        const l = list orelse return ds.DSERR_INVALIDPARAM;
        for (l[0..n]) |x| if (x.dwOffset != DSBPN_OFFSETSTOP and x.dwOffset >= b.size()) return ds.DSERR_INVALIDPARAM;
        copy = a.dupe(t.DSBPOSITIONNOTIFY, l[0..n]) catch return ds.E_OUTOFMEMORY;
    }
    mixer.lock.take();
    const old = b.notifies;
    b.notifies = copy;
    mixer.lock.give();
    if (old.len > 0) a.free(old);
    return ds.DS_OK;
}

const notify_vtbl = ds.vtable(.{ ifcQuery("notify"), ifcAddRef("notify"), ifcRelease("notify"), SetNotificationPositions });

// IKSPROPERTYSET: no property sets (EAX, the drivers' own): games
// asking go without

fn KsGet(_: *Ifc, _: ?*const GUID, _: u32, _: P, _: u32, _: P, _: u32, got: ?*u32) callconv(cc) HRESULT {
    if (got) |g| g.* = 0;
    return ds.E_PROP_SET_UNSUPPORTED;
}

fn KsSet(_: *Ifc, _: ?*const GUID, _: u32, _: P, _: u32, _: P, _: u32) callconv(cc) HRESULT {
    return ds.E_PROP_SET_UNSUPPORTED;
}

fn KsQuerySupport(_: *Ifc, _: ?*const GUID, _: u32, support: ?*u32) callconv(cc) HRESULT {
    if (support) |s| s.* = 0;
    return ds.E_PROP_SET_UNSUPPORTED;
}

const ks_vtbl = ds.vtable(.{ ifcQuery("ks"), ifcAddRef("ks"), ifcRelease("ks"), KsGet, KsSet, KsQuerySupport });
