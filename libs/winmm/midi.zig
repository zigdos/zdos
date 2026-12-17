// MIDI OUT: one device, MIDI.ZDL's synthesizer (FM, or a SoundFont
// by %MIDISYNTH%) played into ZDOS's sound, a thread per open device.
// Short messages sound at once (50 ms ahead at most); streams
// (midiStream) are timed in samples. The MCI sequencer (mci.zig)
// plays songs on the same device. No MIDI in.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../winmm.zig");
const program_volume = @import("volume.zig");
const w = zdos.win32;
const m = zdos.winmm_api;
const cc = w.cc;
const a = zdos.allocator;
const UINT = w.UINT;
const HANDLE = w.HANDLE;
const MMRESULT = u32;
const MIDIHDR = m.MIDIHDR;
const K = core.K;

const MMSYSERR_NOERROR = 0;
const MMSYSERR_BADDEVICEID = 2;
const MMSYSERR_ALLOCATED = 4;
const MMSYSERR_INVALHANDLE = 5;
const MMSYSERR_NODRIVER = 6;
const MMSYSERR_NOMEM = 7;
const MMSYSERR_NOTSUPPORTED = 8;
const MMSYSERR_INVALPARAM = 11;
const MIDIERR_UNPREPARED = 64;
const MIDIERR_STILLPLAYING = 65;

const MIDI_MAPPER: u32 = 0xFFFFFFFF;
const CALLBACK_TYPEMASK = 0x70000;
const CALLBACK_WINDOW = 0x10000;
const CALLBACK_THREAD = 0x20000;
const CALLBACK_FUNCTION = 0x30000;
const CALLBACK_EVENT = 0x50000;
const MOM_OPEN = 0x3C7;
const MOM_CLOSE = 0x3C8;
const MOM_DONE = 0x3C9;
const MOM_POSITIONCB = 0x3CA;
const MHDR_DONE = 0x1;
const MHDR_PREPARED = 0x2;
const MHDR_INQUEUE = 0x4;
const MHDR_ISSTRM = 0x8;
const MEVT_F_LONG: u32 = 0x80000000;
const MEVT_F_CALLBACK: u32 = 0x40000000;
const MEVT_SHORTMSG = 0x00;
const MEVT_TEMPO = 0x01;
const MEVT_LONGMSG = 0x80;
const MIDIPROP_SET: u32 = 0x80000000;
const MIDIPROP_GET: u32 = 0x40000000;
const MIDIPROP_TIMEDIV = 1;
const MIDIPROP_TEMPO = 2;
const TIME_MS = 1;
const TIME_MIDI = 0x10;
const TIME_TICKS = 0x20;

// MIDI.ZDL (ports/media/midi): exports.def's slots, C convention
pub const Midi = opaque {};
const Event = *const fn (*Midi, c_int, c_int, c_int) callconv(.c) void;
pub const MidiApi = extern struct {
    slots: usize,
    open: *const fn (c_int, ?[*:0]const u8) callconv(.c) ?*Midi,
    open_memory: *const anyopaque,
    close: *const fn (*Midi) callconv(.c) void,
    synth: *const fn (*Midi) callconv(.c) c_int,
    set_output: *const fn (*Midi, c_int, c_int) callconv(.c) c_int,
    set_volume: *const fn (*Midi, c_int) callconv(.c) void,
    load: *const anyopaque,
    load_memory: *const fn (*Midi, *const anyopaque, c_int) callconv(.c) c_int,
    stop: *const fn (*Midi) callconv(.c) void,
    restart: *const fn (*Midi) callconv(.c) void,
    set_loop: *const fn (*Midi, c_int) callconv(.c) void,
    finished: *const fn (*Midi) callconv(.c) c_int,
    length_ms: *const fn (*Midi) callconv(.c) c_uint,
    position_ms: *const fn (*Midi) callconv(.c) c_uint,
    render: *const fn (*Midi, [*]i16, c_int, c_int) callconv(.c) void,
    render_float: *const anyopaque,
    note_on: Event,
    note_off: *const anyopaque,
    program: *const anyopaque,
    control: Event,
    pitch_bend: *const anyopaque,
    channel_pressure: *const anyopaque,
    write: *const fn (*Midi, [*]const u8, c_int) callconv(.c) void,
    reset: *const fn (*Midi) callconv(.c) void,
};

var lib: ?*const MidiApi = null;
var lib_tried = false;
var lib_lock: Spin = .{};

pub fn api() ?*const MidiApi {
    lib_lock.take();
    defer lib_lock.give();
    if (!lib_tried) {
        lib_tried = true;
        lib = zdos.library(MidiApi, "MIDI") catch null;
    }
    return lib;
}

// A device: MIDI.ZDL and a sound card
pub fn present() bool {
    return zdos.table().sound.volume() >= 0 and api() != null;
}

pub const rate = 44100;
const block = 256; // frames a step renders at most
const ahead = rate * 4 / 20; // bytes in the card at most: 50 ms
const idle_ms = 10000; // no message this long: no rendering

pub const Spin = struct {
    v: std.atomic.Value(u32) = .init(0),

    pub fn take(s: *Spin) void {
        while (s.v.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) K().Sleep(0);
    }

    pub fn give(s: *Spin) void {
        s.v.store(0, .release);
    }
};

// What a step tells the program, after it
const Tell = struct { msg: UINT, hdr: *MIDIHDR };
const Told = struct {
    list: [16]Tell = undefined,
    n: usize = 0,
    end: bool = false, // a song ended

    fn full(t: *const Told) bool {
        return t.n + 2 > t.list.len;
    }

    fn add(t: *Told, msg: UINT, hdr: *MIDIHDR) void {
        t.list[t.n] = .{ .msg = msg, .hdr = hdr };
        t.n += 1;
    }
};


pub const Out = struct {
    synth: *Midi,
    sound: i32,
    lock: Spin = .{},
    wake: HANDLE,
    thread: HANDLE = 0,
    closing: std.atomic.Value(bool) = .init(false),
    callback: usize = 0,
    instance: usize = 0,
    kind: u32 = 0,
    volume: u32 = 0xFFFFFFFF,
    status: u8 = 0, // running status
    last: u64 = 0, // ms: the last message
    // a stream's (midiStreamOpen):
    stream: bool = false,
    playing: bool = false,
    queue: std.ArrayListUnmanaged(*MIDIHDR) = .empty,
    at: usize = 0, // the next event in queue[0]
    loaded: bool = false, // its wait counted
    wait: f64 = 0, // frames until it
    delta: u32 = 0, // its ticks
    tempo: u32 = 500000, // microseconds a quarter note
    div: u32 = 480, // ticks a quarter note (or SMPTE's)
    ticks: u64 = 0, // the played events'
    since: f64 = 0, // frames since the last one
    frames: u64 = 0, // rendered while playing
    // a song's (the MCI sequencer): rendered while on, up to end_ms;
    // its tail after a natural end:
    song: bool = false,
    song_on: bool = false,
    tail: bool = false,
    end_ms: u32 = 0,
    on_end: ?*const fn (usize) void = null,
    end_ctx: usize = 0,

    pub fn take(o: *Out) void {
        o.lock.take();
    }

    pub fn give(o: *Out) void {
        o.lock.give();
    }

    fn busy(o: *const Out) bool {
        if (o.song) return o.song_on or o.tail;
        if (o.stream and o.playing and (o.loaded or o.queue.items.len > 0)) return true;
        return zdos.millis() -% o.last < idle_ms;
    }

    pub fn wakeUp(o: *Out) void {
        _ = K().SetEvent(o.wake);
    }

    fn perTick(o: *const Out) f64 {
        if (o.div & 0x8000 != 0) {
            // SMPTE: frames a second (negative), ticks a frame:
            const fps: f64 = @floatFromInt(-@as(i32, @as(i8, @bitCast(@as(u8, @truncate(o.div >> 8))))));
            const tpf: f64 = @floatFromInt(@max(o.div & 0xFF, 1));
            return rate / (@max(fps, 1) * tpf);
        }
        const div: f64 = @floatFromInt(if (o.div == 0) 480 else o.div);
        return @as(f64, rate) * @as(f64, @floatFromInt(o.tempo)) / 1e6 / div;
    }

    // A message as the program gave it (running status kept)
    pub fn short(o: *Out, msg: u32) void {
        const b = [3]u8{ @truncate(msg), @truncate(msg >> 8), @truncate(msg >> 16) };
        var st = b[0];
        var data: []const u8 = b[1..];
        if (st >= 0xF0) {
            if (st < 0xF8) o.status = 0; // system: skipped
            return;
        }
        if (st >= 0x80) o.status = st else {
            st = o.status;
            if (st == 0) return;
            data = b[0..2];
        }
        const n: c_int = if (st & 0xF0 == 0xC0 or st & 0xF0 == 0xD0) 2 else 3;
        const bytes = [3]u8{ st, data[0] & 0x7F, data[1] & 0x7F };
        lib.?.write(o.synth, &bytes, n);
    }

    // System exclusive: GM, GS and XG resets reset; any channel
    // messages among it are played
    pub fn long(o: *Out, data: []const u8) void {
        const gm = [_]u8{ 0xF0, 0x7E, 0x7F, 0x09, 0x01, 0xF7 };
        const gs = [_]u8{ 0xF0, 0x41, 0x10, 0x42, 0x12, 0x40, 0x00, 0x7F, 0x00, 0x41, 0xF7 };
        const xg = [_]u8{ 0xF0, 0x43, 0x10, 0x4C, 0x00, 0x00, 0x7E, 0x00, 0xF7 };
        const L = lib.?;
        if (sysex(data, &gm, 2) or sysex(data, &gs, 2) or sysex(data, &xg, 2)) {
            L.reset(o.synth);
            o.status = 0;
            return;
        }
        if (data.len > 0) L.write(o.synth, data.ptr, @intCast(@min(data.len, 1 << 20)));
        o.status = 0;
    }

    // Every channel's notes released (the sustain pedal up)
    pub fn notesOff(o: *Out) void {
        const L = lib.?;
        for (0..16) |ch| {
            L.control(o.synth, @intCast(ch), 64, 0);
            L.control(o.synth, @intCast(ch), 123, 0);
        }
    }

    // The next stream event's wait counted; buffers played through
    // done on the way. False: none (or the list is full)
    fn load(o: *Out, t: *Told) bool {
        while (o.queue.items.len > 0) {
            const h = o.queue.items[0];
            const data = bytesOf(h);
            if (o.at + 12 <= data.len) {
                o.delta = std.mem.readInt(u32, data[o.at..][0..4], .little);
                o.wait += @as(f64, @floatFromInt(o.delta)) * o.perTick();
                o.loaded = true;
                return true;
            }
            _ = o.queue.orderedRemove(0);
            o.at = 0;
            h.dwFlags = (h.dwFlags | MHDR_DONE) & ~@as(u32, MHDR_INQUEUE);
            t.add(MOM_DONE, h);
            if (t.full()) return false;
        }
        return false;
    }

    // The loaded event played
    fn dispatch(o: *Out, t: *Told) void {
        const h = o.queue.items[0];
        const data = bytesOf(h);
        const at = o.at;
        const ev = std.mem.readInt(u32, data[at + 8 ..][0..4], .little);
        var size: usize = 12;
        if (ev & MEVT_F_LONG != 0) size += ((ev & 0xFFFFFF) + 3) & ~@as(usize, 3);
        switch (@as(u8, @truncate(ev >> 24)) & 0xBF) {
            MEVT_SHORTMSG => o.short(ev & 0xFFFFFF),
            MEVT_TEMPO => o.tempo = @max(ev & 0xFFFFFF, 1),
            MEVT_LONGMSG => {
                const from = @min(at + 12, data.len);
                o.long(data[from..@min(from + (ev & 0xFFFFFF), data.len)]);
            },
            else => {}, // NOP, COMMENT, VERSION
        }
        o.ticks += o.delta;
        o.since = 0;
        o.at = at + size;
        o.loaded = false;
        o.last = zdos.millis();
        if (ev & MEVT_F_CALLBACK != 0) {
            h.dwOffset = @intCast(at);
            t.add(MOM_POSITIONCB, h);
        }
    }

    // Up to a block into pcm, the stream's events at their frames,
    // or the song's: the frames
    fn step(o: *Out, pcm: []i16, t: *Told) usize {
        const L = lib.?;
        if (o.song) {
            L.render(o.synth, pcm.ptr, block, 0);
            if (o.song_on and L.position_ms(o.synth) >= o.end_ms) {
                o.song_on = false;
                if (o.end_ms < L.length_ms(o.synth)) o.notesOff() else o.tail = true;
                t.end = true;
            } else if (o.tail and L.finished(o.synth) != 0) o.tail = false;
            return block;
        }
        var done: usize = 0;
        while (done < block) {
            var n: usize = block - done;
            if (o.stream and o.playing) {
                if (t.full()) break;
                if (o.loaded or o.load(t)) {
                    if (o.wait <= 0) {
                        o.dispatch(t);
                        continue;
                    }
                    n = @min(n, @as(usize, @intFromFloat(@ceil(o.wait))));
                    o.wait -= @floatFromInt(n);
                } else if (t.full()) break;
                o.since += @floatFromInt(n);
                o.frames += n;
            }
            L.render(o.synth, pcm[done * 2 ..].ptr, @intCast(n), 0);
            done += n;
        }
        return done;
    }

    // Frames in the card, not heard yet
    fn queued(o: *const Out) u64 {
        return zdos.table().sound.queued(o.sound) / 4;
    }
};

fn sysex(data: []const u8, want: []const u8, any: usize) bool {
    // byte `any` (the device ID) may be any:
    if (data.len < want.len) return false;
    for (want, 0..) |c, i| if (i != any and data[i] != c) return false;
    return true;
}

fn bytesOf(h: *MIDIHDR) []const u8 {
    const p = h.lpData orelse return &.{};
    return p[0..@min(h.dwBytesRecorded, h.dwBufferLength)];
}

fn renderer(p: ?*anyopaque) callconv(cc) u32 {
    const o: *Out = @ptrCast(@alignCast(p.?));
    var pcm: [2 * block]i16 = undefined;
    while (!o.closing.load(.acquire)) {
        if (!o.busy()) {
            _ = K().WaitForSingleObject(o.wake, 100);
            continue;
        }
        if (zdos.table().sound.queued(o.sound) > ahead) {
            K().Sleep(4);
            continue;
        }
        var t: Told = .{};
        o.take();
        const n = o.step(&pcm, &t);
        o.give();
        const bytes = std.mem.sliceAsBytes(pcm[0 .. n * 2]);
        var at: usize = 0;
        while (at < bytes.len) {
            const r = zdos.table().sound.write(o.sound, bytes[at..].ptr, bytes.len - at);
            if (r <= 0) break;
            at += @intCast(r);
        }
        for (t.list[0..t.n]) |x| tell(o, x.msg, @intFromPtr(x.hdr));
        if (t.end) if (o.on_end) |f| f(o.end_ctx);
    }
    return 0;
}

var default_volume: u32 = 0xFFFFFFFF;

fn percent(v: u32) c_int {
    const l = v & 0xFFFF;
    const r = v >> 16;
    return @intCast((l + r) * 100 / 2 / 0xFFFF);
}

pub const OpenError = error{ NoDriver, Allocated, NoMemory };

// A synthesizer and its card output, and their thread: for a
// program's messages, its stream, or a song (MCI's)
pub const Use = enum { messages, stream, song };

pub fn open(use: Use) OpenError!*Out {
    if (zdos.table().sound.volume() < 0) return error.NoDriver;
    const L = api() orelse return error.NoDriver;
    const s = L.open(0, null) orelse return error.NoMemory;
    if (L.set_output(s, rate, 2) != 0) {
        L.close(s);
        return error.NoDriver;
    }
    L.set_volume(s, percent(default_volume));
    const h = zdos.table().sound.open(rate, 2, 16);
    if (h < 0) {
        L.close(s);
        return error.Allocated;
    }
    const o = a.create(Out) catch {
        zdos.table().sound.close(h, true);
        L.close(s);
        return error.NoMemory;
    };
    o.* = .{ .synth = s, .sound = h, .wake = K().CreateEventW(null, 0, 0, null), .stream = use == .stream, .song = use == .song, .volume = default_volume };
    o.thread = K().CreateThread(null, 0, renderer, o, 0, null);
    if (o.thread == 0) {
        _ = K().CloseHandle(o.wake);
        zdos.table().sound.close(h, true);
        L.close(s);
        a.destroy(o);
        return error.NoMemory;
    }
    program_volume.track(h);
    return o;
}

pub fn close(o: *Out) void {
    o.closing.store(true, .release);
    o.wakeUp();
    _ = K().WaitForSingleObject(o.thread, 5000);
    _ = K().CloseHandle(o.thread);
    _ = K().CloseHandle(o.wake);
    program_volume.untrack(o.sound);
    zdos.table().sound.close(o.sound, false);
    lib.?.close(o.synth);
    o.queue.deinit(a);
    a.destroy(o);
}

// The open devices (a handle is looked for, never followed)
var live: [32]?*Out = @splat(null);
var live_lock: Spin = .{};

fn enlist(o: *Out) bool {
    live_lock.take();
    defer live_lock.give();
    for (&live) |*x| if (x.* == null) {
        x.* = o;
        return true;
    };
    return false;
}

fn delist(o: *Out) void {
    live_lock.take();
    defer live_lock.give();
    for (&live) |*x| if (x.* == o) {
        x.* = null;
    };
}

fn outOf(h: HANDLE) ?*Out {
    if (h == 0) return null;
    live_lock.take();
    defer live_lock.give();
    for (live[0..]) |x| if (x) |o| if (@intFromPtr(o) == h) return o;
    return null;
}

fn streamOf(h: HANDLE) ?*Out {
    const o = outOf(h) orelse return null;
    return if (o.stream) o else null;
}

fn errorOf(e: OpenError) MMRESULT {
    return switch (e) {
        error.NoDriver => MMSYSERR_NODRIVER,
        error.Allocated => MMSYSERR_ALLOCATED,
        error.NoMemory => MMSYSERR_NOMEM,
    };
}

// The program told, its chosen way
fn tell(o: *Out, msg: UINT, p1: usize) void {
    const h = @intFromPtr(o);
    switch (o.kind & CALLBACK_TYPEMASK) {
        CALLBACK_FUNCTION => if (o.callback != 0) {
            const f: *const fn (HANDLE, UINT, usize, usize, usize) callconv(cc) void = @ptrFromInt(o.callback);
            f(h, msg, o.instance, p1, 0);
        },
        CALLBACK_WINDOW => if (core.U()) |u| {
            _ = u.PostMessageW(o.callback, msg, h, @bitCast(p1));
        },
        CALLBACK_THREAD => if (core.U()) |u| {
            _ = u.PostThreadMessageW(@truncate(o.callback), msg, h, @bitCast(p1));
        },
        CALLBACK_EVENT => _ = K().SetEvent(o.callback),
        else => {},
    }
}

// THE DEVICE

pub fn midiOutGetNumDevs() callconv(cc) UINT {
    return @intFromBool(present());
}

fn isDevice(id: usize) bool {
    return id == 0 or id == MIDI_MAPPER or id == std.math.maxInt(usize) or outOf(id) != null;
}

fn caps(comptime T: type, id: usize, out: ?*anyopaque, size: UINT) MMRESULT {
    if (!isDevice(id)) return MMSYSERR_BADDEVICEID;
    if (!present()) return MMSYSERR_NODRIVER;
    const o: *align(1) T = @ptrCast(out orelse return MMSYSERR_INVALPARAM);
    if (size < @sizeOf(T)) return MMSYSERR_INVALPARAM;
    o.* = std.mem.zeroes(T);
    o.wMid = 0xFFFF;
    o.vDriverVersion = 0x0100;
    const mapper = id == MIDI_MAPPER or id == std.math.maxInt(usize);
    const name = if (mapper) "ZDOS MIDI mapper" else "ZDOS MIDI synth";
    for (name, 0..) |c, i| o.szPname[i] = c;
    o.wTechnology = if (mapper) 5 else 7; // MOD_MAPPER, MOD_SWSYNTH
    o.wVoices = 32;
    o.wNotes = 32;
    o.wChannelMask = 0xFFFF;
    o.dwSupport = 0x1 | 0x2 | 0x8; // VOLUME, LRVOLUME, STREAM
    return MMSYSERR_NOERROR;
}

fn Caps(comptime C: type) type {
    return extern struct { wMid: u16, wPid: u16, vDriverVersion: u32, szPname: [32]C, wTechnology: u16, wVoices: u16, wNotes: u16, wChannelMask: u16, dwSupport: u32 };
}

pub fn midiOutGetDevCapsW(id: usize, out: ?*anyopaque, size: UINT) callconv(cc) MMRESULT {
    return caps(Caps(u16), id, out, size);
}

pub fn midiOutGetDevCapsA(id: usize, out: ?*anyopaque, size: UINT) callconv(cc) MMRESULT {
    return caps(Caps(u8), id, out, size);
}

fn openOut(out: ?*HANDLE, id: UINT, callback: usize, instance: usize, flags: u32, stream: bool) MMRESULT {
    const p = out orelse return MMSYSERR_INVALPARAM;
    p.* = 0;
    if (id != 0 and id != MIDI_MAPPER) return MMSYSERR_BADDEVICEID;
    const o = open(if (stream) .stream else .messages) catch |e| return errorOf(e);
    o.callback = callback;
    o.instance = instance;
    o.kind = flags;
    if (!enlist(o)) {
        close(o);
        return MMSYSERR_ALLOCATED;
    }
    p.* = @intFromPtr(o);
    tell(o, MOM_OPEN, 0);
    return MMSYSERR_NOERROR;
}

pub fn midiOutOpen(out: ?*HANDLE, id: UINT, callback: usize, instance: usize, flags: u32) callconv(cc) MMRESULT {
    return openOut(out, id, callback, instance, flags, false);
}

pub fn midiOutClose(h: HANDLE) callconv(cc) MMRESULT {
    const o = outOf(h) orelse return MMSYSERR_INVALHANDLE;
    o.take();
    const left = o.queue.items.len;
    o.give();
    if (left > 0) return MIDIERR_STILLPLAYING;
    delist(o);
    tell(o, MOM_CLOSE, 0);
    close(o);
    return MMSYSERR_NOERROR;
}

pub fn midiOutShortMsg(h: HANDLE, msg: u32) callconv(cc) MMRESULT {
    const o = outOf(h) orelse return MMSYSERR_INVALHANDLE;
    o.take();
    const idle = !o.busy();
    o.short(msg);
    o.last = zdos.millis();
    o.give();
    if (idle) o.wakeUp();
    return MMSYSERR_NOERROR;
}

pub fn midiOutLongMsg(h: HANDLE, hdr: ?*MIDIHDR, _: UINT) callconv(cc) MMRESULT {
    const o = outOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = hdr orelse return MMSYSERR_INVALPARAM;
    if (p.dwFlags & MHDR_PREPARED == 0) return MIDIERR_UNPREPARED;
    if (p.dwFlags & MHDR_INQUEUE != 0) return MIDIERR_STILLPLAYING;
    const data = if (p.lpData) |d| d[0..p.dwBufferLength] else &[_]u8{};
    o.take();
    const idle = !o.busy();
    o.long(data);
    o.last = zdos.millis();
    o.give();
    if (idle) o.wakeUp();
    p.dwFlags |= MHDR_DONE;
    tell(o, MOM_DONE, @intFromPtr(p));
    return MMSYSERR_NOERROR;
}

pub fn midiOutPrepareHeader(h: HANDLE, hdr: ?*MIDIHDR, _: UINT) callconv(cc) MMRESULT {
    _ = outOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = hdr orelse return MMSYSERR_INVALPARAM;
    if (p.lpData == null) return MMSYSERR_INVALPARAM;
    p.dwFlags = (p.dwFlags | MHDR_PREPARED) & ~@as(u32, MHDR_DONE | MHDR_INQUEUE);
    return MMSYSERR_NOERROR;
}

pub fn midiOutUnprepareHeader(h: HANDLE, hdr: ?*MIDIHDR, _: UINT) callconv(cc) MMRESULT {
    _ = outOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = hdr orelse return MMSYSERR_INVALPARAM;
    if (p.dwFlags & MHDR_INQUEUE != 0) return MIDIERR_STILLPLAYING;
    p.dwFlags &= ~@as(u32, MHDR_PREPARED);
    return MMSYSERR_NOERROR;
}

// The stream's buffers done (and its position 0 if stop); all
// notes off, or (reset) every channel as at the start
fn flush(o: *Out, stop: bool, reset: bool) void {
    var gone: std.ArrayListUnmanaged(*MIDIHDR) = .empty;
    defer gone.deinit(a);
    o.take();
    gone.appendSlice(a, o.queue.items) catch {};
    o.queue.clearRetainingCapacity();
    o.at = 0;
    o.loaded = false;
    o.wait = 0;
    if (stop) {
        o.playing = false;
        o.ticks = 0;
        o.since = 0;
        o.frames = 0;
    }
    if (reset) {
        lib.?.reset(o.synth);
        o.status = 0;
    } else o.notesOff();
    o.last = zdos.millis();
    o.give();
    o.wakeUp();
    for (gone.items) |p| {
        p.dwFlags = (p.dwFlags | MHDR_DONE) & ~@as(u32, MHDR_INQUEUE);
        tell(o, MOM_DONE, @intFromPtr(p));
    }
}

pub fn midiOutReset(h: HANDLE) callconv(cc) MMRESULT {
    const o = outOf(h) orelse return MMSYSERR_INVALHANDLE;
    flush(o, o.stream, true);
    return MMSYSERR_NOERROR;
}

// By a handle, that device; by the device's ID, every one
// opened after
pub fn midiOutSetVolume(h: HANDLE, v: u32) callconv(cc) MMRESULT {
    if (outOf(h)) |o| {
        o.take();
        o.volume = v;
        lib.?.set_volume(o.synth, percent(v));
        o.give();
        return MMSYSERR_NOERROR;
    }
    if (!isDevice(h)) return MMSYSERR_INVALHANDLE;
    default_volume = v;
    return MMSYSERR_NOERROR;
}

pub fn midiOutGetVolume(h: HANDLE, v: ?*u32) callconv(cc) MMRESULT {
    const p = v orelse return MMSYSERR_INVALPARAM;
    if (outOf(h)) |o| {
        p.* = o.volume;
        return MMSYSERR_NOERROR;
    }
    if (!isDevice(h)) return MMSYSERR_INVALHANDLE;
    p.* = default_volume;
    return MMSYSERR_NOERROR;
}

pub fn midiOutGetID(h: HANDLE, id: ?*UINT) callconv(cc) MMRESULT {
    _ = outOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = id orelse return MMSYSERR_INVALPARAM;
    p.* = 0;
    return MMSYSERR_NOERROR;
}

pub fn midiOutMessage(h: HANDLE, _: UINT, _: usize, _: usize) callconv(cc) MMRESULT {
    _ = outOf(h) orelse return MMSYSERR_INVALHANDLE;
    return MMSYSERR_NOTSUPPORTED;
}

// Patch caching: a software synthesizer has every patch
pub fn midiOutCachePatches(h: HANDLE, _: UINT, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    _ = outOf(h) orelse return MMSYSERR_INVALHANDLE;
    return MMSYSERR_NOTSUPPORTED;
}

pub fn midiOutCacheDrumPatches(h: HANDLE, _: UINT, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    _ = outOf(h) orelse return MMSYSERR_INVALHANDLE;
    return MMSYSERR_NOTSUPPORTED;
}

// STREAMS: MIDIEVENTs (ticks to wait, stream ID, event, its bytes
// if long) in buffers played in order; paused at first

pub fn midiStreamOpen(out: ?*HANDLE, id: ?*UINT, n: u32, callback: usize, instance: usize, flags: u32) callconv(cc) MMRESULT {
    const dev = id orelse return MMSYSERR_INVALPARAM;
    if (n != 1) return MMSYSERR_INVALPARAM;
    return openOut(out, dev.*, callback, instance, flags, true);
}

pub fn midiStreamClose(h: HANDLE) callconv(cc) MMRESULT {
    const o = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    flush(o, true, false);
    delist(o);
    tell(o, MOM_CLOSE, 0);
    close(o);
    return MMSYSERR_NOERROR;
}

pub fn midiStreamOut(h: HANDLE, hdr: ?*MIDIHDR, _: UINT) callconv(cc) MMRESULT {
    const o = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = hdr orelse return MMSYSERR_INVALPARAM;
    if (p.dwFlags & MHDR_PREPARED == 0) return MIDIERR_UNPREPARED;
    if (p.dwFlags & MHDR_INQUEUE != 0) return MIDIERR_STILLPLAYING;
    p.dwFlags = (p.dwFlags | MHDR_INQUEUE | MHDR_ISSTRM) & ~@as(u32, MHDR_DONE);
    p.dwOffset = 0;
    o.take();
    o.queue.append(a, p) catch {
        o.give();
        p.dwFlags &= ~@as(u32, MHDR_INQUEUE);
        return MMSYSERR_NOMEM;
    };
    o.give();
    o.wakeUp();
    return MMSYSERR_NOERROR;
}

// MIDIPROPTIMEDIV and MIDIPROPTEMPO: their size, their value
pub fn midiStreamProperty(h: HANDLE, data: ?*anyopaque, flags: u32) callconv(cc) MMRESULT {
    const o = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p: *align(1) [2]u32 = @ptrCast(data orelse return MMSYSERR_INVALPARAM);
    const set = flags & MIDIPROP_SET != 0;
    if (set == (flags & MIDIPROP_GET != 0)) return MMSYSERR_INVALPARAM;
    o.take();
    defer o.give();
    switch (flags & 0xFFFF) {
        MIDIPROP_TIMEDIV => if (set) {
            if (p[1] == 0) return MMSYSERR_INVALPARAM;
            o.div = p[1];
        } else {
            p[1] = o.div;
        },
        MIDIPROP_TEMPO => if (set) {
            o.tempo = @max(p[1], 1);
        } else {
            p[1] = o.tempo;
        },
        else => return MMSYSERR_INVALPARAM,
    }
    return MMSYSERR_NOERROR;
}

pub fn midiStreamRestart(h: HANDLE) callconv(cc) MMRESULT {
    const o = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    o.take();
    o.playing = true;
    o.last = zdos.millis();
    o.give();
    o.wakeUp();
    return MMSYSERR_NOERROR;
}

pub fn midiStreamPause(h: HANDLE) callconv(cc) MMRESULT {
    const o = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    o.take();
    o.playing = false;
    o.notesOff();
    o.last = zdos.millis();
    o.give();
    return MMSYSERR_NOERROR;
}

pub fn midiStreamStop(h: HANDLE) callconv(cc) MMRESULT {
    const o = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    flush(o, true, false);
    return MMSYSERR_NOERROR;
}

// Where the listener is: rendered less what the card still holds
pub fn midiStreamPosition(h: HANDLE, t: ?*m.MMTIME, size: UINT) callconv(cc) MMRESULT {
    const o = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = t orelse return MMSYSERR_INVALPARAM;
    if (size < 8) return MMSYSERR_INVALPARAM;
    o.take();
    defer o.give();
    const held: f64 = @floatFromInt(o.queued());
    const per = o.perTick();
    var ticks = @as(f64, @floatFromInt(o.ticks)) + (o.since - held) / per;
    // not past the next event (or the last, none queued):
    ticks = @min(ticks, @as(f64, @floatFromInt(o.ticks + @as(u64, if (o.loaded) o.delta else 0))));
    const whole: u64 = if (ticks > 0) @intFromFloat(ticks) else 0;
    switch (p.wType) {
        TIME_TICKS => p.u = @truncate(whole),
        // song position: sixteenth notes:
        TIME_MIDI => p.u = @truncate(if (o.div & 0x8000 == 0) whole * 4 / @max(o.div, 1) else 0),
        else => {
            p.wType = TIME_MS;
            p.u = @truncate((o.frames -| o.queued()) * 1000 / rate);
        },
    }
    return MMSYSERR_NOERROR;
}
