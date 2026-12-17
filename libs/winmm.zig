// WINMM.ZDL: multimedia timers, waveOut, PlaySound, MMIO, MIDI out
// and MCI on ZDOS's sound and clock
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const m = zdos.winmm_api;
const Api = m.Api;

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("winmm/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 2, 0, 0 };

pub const cc = w.cc;
const BOOL = w.BOOL;
const UINT = w.UINT;
const HANDLE = w.HANDLE;
const HWND = w.HWND;
const MMRESULT = u32;
const a = zdos.allocator;
const acm = @import("winmm/acm.zig");
const absent = @import("winmm/absent.zig");
const midi = @import("winmm/midi.zig");
const mci = @import("winmm/mci.zig");
const program_volume = @import("winmm/volume.zig");

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(10000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| @field(t, f.name) = &@field(@This(), f.name);
    break :blk t;
};

const MMSYSERR_NOERROR = 0;
const MMSYSERR_ERROR = 1;
const MMSYSERR_BADDEVICEID = 2;
const MMSYSERR_ALLOCATED = 4;
const MMSYSERR_INVALHANDLE = 5;
const MMSYSERR_NODRIVER = 6;
const MMSYSERR_NOMEM = 7;
const MMSYSERR_NOTSUPPORTED = 8;
const MMSYSERR_INVALPARAM = 11;
const WAVERR_BADFORMAT = 32;
const WAVERR_STILLPLAYING = 33;
const WAVERR_UNPREPARED = 34;
const TIMERR_NOCANDO = 97;
const JOYERR_UNPLUGGED = 167;
const MCIERR_UNSUPPORTED_FUNCTION = 256 + 18;

var kernel: ?*const zdos.kernel_api.Api = null;
var user: ?*const zdos.user_api.Api = null;

pub fn K() *const zdos.kernel_api.Api {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch @panic("KERNEL.ZDL");
    return kernel.?;
}

pub fn U() ?*const zdos.user_api.Api {
    if (user == null) user = zdos.library(zdos.user_api.Api, "USER") catch null;
    return user;
}

// THE CLOCK AND TIMERS

fn timeGetTime() callconv(cc) u32 {
    return @truncate(zdos.millis());
}

fn timeBeginPeriod(p: UINT) callconv(cc) MMRESULT {
    return if (p == 0) TIMERR_NOCANDO else MMSYSERR_NOERROR;
}

fn timeEndPeriod(p: UINT) callconv(cc) MMRESULT {
    return if (p == 0) TIMERR_NOCANDO else MMSYSERR_NOERROR;
}

fn timeGetDevCaps(caps: ?*m.TIMECAPS, size: UINT) callconv(cc) MMRESULT {
    const c = caps orelse return MMSYSERR_INVALPARAM;
    if (size < @sizeOf(m.TIMECAPS)) return MMSYSERR_INVALPARAM;
    c.* = .{ .wPeriodMin = 1, .wPeriodMax = 1000000 };
    return MMSYSERR_NOERROR;
}

const TIME_MS = 1;
const TIME_SAMPLES = 2;
const TIME_BYTES = 4;

fn timeGetSystemTime(t: ?*m.MMTIME, _: UINT) callconv(cc) MMRESULT {
    const p = t orelse return MMSYSERR_INVALPARAM;
    p.wType = TIME_MS;
    p.u = timeGetTime();
    return MMSYSERR_NOERROR;
}

const TIME_PERIODIC = 1;
const TIME_CALLBACK_EVENT_SET = 0x10;
const TIME_CALLBACK_EVENT_PULSE = 0x20;

const Timer = struct {
    id: UINT,
    delay: UINT,
    periodic: bool,
    event: bool,
    callback: usize,
    user: usize,
    stop: std.atomic.Value(bool) = .init(false),
    thread: HANDLE = 0,
    thread_id: u32 = 0,
    // set by whichever of the killer and the thread is done first;
    // the second frees it:
    released: std.atomic.Value(bool) = .init(false),
};

// The killer's or the thread's part done: the later one frees it
fn release(t: *Timer) void {
    if (t.released.swap(true, .acq_rel)) a.destroy(t);
}

var timers_lock: std.atomic.Value(u32) = .init(0);
var timers: std.ArrayListUnmanaged(*Timer) = .empty;
var next_timer: UINT = 1;

fn lock() void {
    while (timers_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) K().Sleep(0);
}

fn unlock() void {
    timers_lock.store(0, .release);
}

fn timerThread(p: ?*anyopaque) callconv(cc) u32 {
    const t: *Timer = @ptrCast(@alignCast(p.?));
    var due = zdos.millis() + t.delay;
    while (!t.stop.load(.acquire)) {
        const now = zdos.millis();
        if (now < due) {
            K().Sleep(@intCast(@min(due - now, 10)));
            continue;
        }
        if (t.event) {
            _ = K().SetEvent(t.callback);
        } else {
            const f: m.TIMECALLBACK = @ptrFromInt(t.callback);
            f(t.id, 0, t.user, 0, 0);
        }
        if (!t.periodic) break;
        due += @max(t.delay, 1);
    }
    release(t);
    return 0;
}

fn timeSetEvent(delay: UINT, _: UINT, callback: usize, user_data: usize, flags: UINT) callconv(cc) MMRESULT {
    if (callback == 0) return 0;
    const t = a.create(Timer) catch return 0;
    lock();
    const id = next_timer;
    next_timer +%= 1;
    if (next_timer == 0) next_timer = 1;
    unlock();
    t.* = .{ .id = id, .delay = delay, .periodic = flags & TIME_PERIODIC != 0, .event = flags & (TIME_CALLBACK_EVENT_SET | TIME_CALLBACK_EVENT_PULSE) != 0, .callback = callback, .user = user_data };
    lock();
    timers.append(a, t) catch {
        unlock();
        a.destroy(t);
        return 0;
    };
    unlock();
    t.thread = K().CreateThread(null, 0, timerThread, t, 0, &t.thread_id);
    if (t.thread == 0) {
        _ = timeKillEvent(id);
        return 0;
    }
    return id;
}

fn timeKillEvent(id: UINT) callconv(cc) MMRESULT {
    lock();
    const t = for (timers.items, 0..) |t, i| {
        if (t.id == id) {
            _ = timers.swapRemove(i);
            break t;
        }
    } else {
        unlock();
        return MMSYSERR_INVALPARAM;
    };
    unlock();
    t.stop.store(true, .release);
    // no thread: freed here; from its own callback: not waited for
    // (it ends after it); a callback past the wait: it frees it:
    if (t.thread == 0) {
        a.destroy(t);
        return MMSYSERR_NOERROR;
    }
    if (t.thread_id != K().GetCurrentThreadId()) _ = K().WaitForSingleObject(t.thread, 1000);
    _ = K().CloseHandle(t.thread);
    release(t);
    return MMSYSERR_NOERROR;
}

// SOUND OUT (waveOut): one device, the card's; its buffers played in
// order by a thread that tells the program as Windows does

const WAVE_FORMAT_PCM = 1;
const WAVE_FORMAT_IEEE_FLOAT = 3;
const WAVE_FORMAT_EXTENSIBLE = 0xFFFE;
const WAVE_FORMAT_QUERY = 0x1;
const WAVE_MAPPER: UINT = 0xFFFFFFFF;
const CALLBACK_TYPEMASK = 0x70000;
const CALLBACK_WINDOW = 0x10000;
const CALLBACK_THREAD = 0x20000;
const CALLBACK_FUNCTION = 0x30000;
const CALLBACK_EVENT = 0x50000;
const WOM_OPEN = 0x3BB;
const WOM_CLOSE = 0x3BC;
const WOM_DONE = 0x3BD;
const WHDR_DONE = 0x1;
const WHDR_PREPARED = 0x2;
const WHDR_BEGINLOOP = 0x4;
const WHDR_ENDLOOP = 0x8;
const WHDR_INQUEUE = 0x10;

const Format = struct {
    rate: u32,
    channels: u32,
    bits: u32, // the program's
    float: bool,

    // What the card gets: 8 bits as they are, the rest as 16
    fn outBits(f: Format) u32 {
        return if (f.bits == 8 and !f.float) 8 else 16;
    }
};

fn formatOf(wf: *align(1) const m.WAVEFORMATEX) ?Format {
    var tag = wf.wFormatTag;
    if (tag == WAVE_FORMAT_EXTENSIBLE and wf.cbSize >= 22) {
        // the subformat GUID's first word: 1 PCM, 3 float:
        const p: [*]const u8 = @ptrCast(wf);
        tag = std.mem.readInt(u16, p[24..26], .little);
    }
    if (wf.nChannels < 1 or wf.nChannels > 2 or wf.nSamplesPerSec < 4000 or wf.nSamplesPerSec > 192000) return null;
    return switch (tag) {
        WAVE_FORMAT_PCM => if (wf.wBitsPerSample == 8 or wf.wBitsPerSample == 16 or wf.wBitsPerSample == 24 or wf.wBitsPerSample == 32) .{ .rate = wf.nSamplesPerSec, .channels = wf.nChannels, .bits = wf.wBitsPerSample, .float = false } else null,
        WAVE_FORMAT_IEEE_FLOAT => if (wf.wBitsPerSample == 32) .{ .rate = wf.nSamplesPerSec, .channels = wf.nChannels, .bits = 32, .float = true } else null,
        else => null,
    };
}

// Samples to the card's format (24, 32 bits and float as 16)
fn writeSamples(handle: i32, f: Format, data: []const u8) void {
    if (f.outBits() == f.bits and !f.float) {
        var done: usize = 0;
        while (done < data.len) {
            const n = zdos.table().sound.write(handle, data[done..].ptr, data.len - done);
            if (n <= 0) return;
            done += @intCast(n);
        }
        return;
    }
    const step: usize = f.bits / 8;
    var out: [4096]i16 = undefined;
    var i: usize = 0;
    while (i + step <= data.len) {
        var n: usize = 0;
        while (n < out.len and i + step <= data.len) : (i += step) {
            out[n] = if (f.float) blk: {
                const v: f32 = @bitCast(std.mem.readInt(u32, data[i..][0..4], .little));
                break :blk @intFromFloat(std.math.clamp(v, -1.0, 1.0) * 32767);
            } else if (f.bits == 24) @truncate(std.mem.readInt(i24, data[i..][0..3], .little) >> 8) else @truncate(std.mem.readInt(i32, data[i..][0..4], .little) >> 16);
            n += 1;
        }
        const bytes = std.mem.sliceAsBytes(out[0..n]);
        var done: usize = 0;
        while (done < bytes.len) {
            const r = zdos.table().sound.write(handle, bytes[done..].ptr, bytes.len - done);
            if (r <= 0) return;
            done += @intCast(r);
        }
    }
}

const Device = struct {
    magic: u32 = 0x574F5554, // "WOUT"
    format: Format,
    handle: i32,
    callback: usize,
    instance: usize,
    kind: u32,
    queue: std.ArrayListUnmanaged(*m.WAVEHDR) = .empty,
    busy: std.atomic.Value(u32) = .init(0),
    wake: HANDLE,
    thread: HANDLE = 0,
    closing: std.atomic.Value(bool) = .init(false),
    paused: std.atomic.Value(bool) = .init(false),
    written: u64 = 0, // bytes the card got (its format)

    fn take(d: *Device) void {
        while (d.busy.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) K().Sleep(0);
    }

    fn give(d: *Device) void {
        d.busy.store(0, .release);
    }
};

fn deviceOf(h: HANDLE) ?*Device {
    if (h == 0 or h % @alignOf(Device) != 0) return null;
    const d: *Device = @ptrFromInt(h);
    return if (d.magic == 0x574F5554) d else null;
}

// The program told, its chosen way
fn tell(d: *Device, msg: UINT, p1: usize) void {
    const h = @intFromPtr(d);
    switch (d.kind & CALLBACK_TYPEMASK) {
        CALLBACK_FUNCTION => if (d.callback != 0) {
            const f: *const fn (HANDLE, UINT, usize, usize, usize) callconv(cc) void = @ptrFromInt(d.callback);
            f(h, msg, d.instance, p1, 0);
        },
        CALLBACK_WINDOW => if (U()) |u| {
            _ = u.PostMessageW(d.callback, msg, h, @bitCast(p1));
        },
        CALLBACK_THREAD => if (U()) |u| {
            _ = u.PostThreadMessageW(@truncate(d.callback), msg, h, @bitCast(p1));
        },
        CALLBACK_EVENT => _ = K().SetEvent(d.callback),
        else => {},
    }
}

fn player(p: ?*anyopaque) callconv(cc) u32 {
    const d: *Device = @ptrCast(@alignCast(p.?));
    while (true) {
        _ = K().WaitForSingleObject(d.wake, 50);
        while (true) {
            if (d.paused.load(.acquire)) break;
            d.take();
            const hdr: ?*m.WAVEHDR = if (d.queue.items.len > 0) d.queue.items[0] else null;
            d.give();
            const h = hdr orelse break;
            const data = if (h.lpData) |x| x[0..h.dwBufferLength] else &[_]u8{};
            const loops: u32 = if (h.dwFlags & WHDR_BEGINLOOP != 0 and h.dwFlags & WHDR_ENDLOOP != 0) @max(h.dwLoops, 1) else 1;
            for (0..loops) |_| {
                if (d.closing.load(.acquire)) break;
                writeSamples(d.handle, d.format, data);
            }
            d.take();
            // reset may have taken it already:
            if (d.queue.items.len > 0 and d.queue.items[0] == h) {
                _ = d.queue.orderedRemove(0);
                d.written += data.len / (d.format.bits / 8) * (d.format.outBits() / 8);
                h.dwFlags = (h.dwFlags | WHDR_DONE) & ~@as(u32, WHDR_INQUEUE);
                d.give();
                tell(d, WOM_DONE, @intFromPtr(h));
            } else d.give();
        }
        if (d.closing.load(.acquire)) return 0;
    }
}

fn waveOutGetNumDevs() callconv(cc) UINT {
    return if (zdos.table().sound.volume() >= 0) 1 else 0;
}

fn devCaps(comptime T: type, id: usize, out: ?*T, size: UINT) MMRESULT {
    if (id != 0 and id != WAVE_MAPPER and @as(u32, @truncate(id)) != WAVE_MAPPER and !(deviceOf(id) != null)) return MMSYSERR_BADDEVICEID;
    if (waveOutGetNumDevs() == 0) return MMSYSERR_NODRIVER;
    const o = out orelse return MMSYSERR_INVALPARAM;
    if (size < @sizeOf(T)) return MMSYSERR_INVALPARAM;
    o.* = std.mem.zeroes(T);
    o.wMid = 0xFFFF;
    o.vDriverVersion = 0x0100;
    const name = "ZDOS sound";
    for (name, 0..) |c, i| o.szPname[i] = c;
    o.dwFormats = 0xFFF; // 11, 22, 44 kHz; 8, 16 bits; mono, stereo
    o.wChannels = 2;
    o.dwSupport = 0x4 | 0x8 | 0x20; // VOLUME, LRVOLUME, SAMPLEACCURATE
    return MMSYSERR_NOERROR;
}

fn waveOutGetDevCapsW(id: usize, out: ?*m.WAVEOUTCAPSW, size: UINT) callconv(cc) MMRESULT {
    return devCaps(m.WAVEOUTCAPSW, id, out, size);
}

fn waveOutGetDevCapsA(id: usize, out: ?*m.WAVEOUTCAPSA, size: UINT) callconv(cc) MMRESULT {
    return devCaps(m.WAVEOUTCAPSA, id, out, size);
}

fn waveOutOpen(out: ?*HANDLE, id: UINT, wf: ?*align(1) const m.WAVEFORMATEX, callback: usize, instance: usize, flags: u32) callconv(cc) MMRESULT {
    if (id != 0 and id != WAVE_MAPPER) return MMSYSERR_BADDEVICEID;
    const fmt = formatOf(wf orelse return MMSYSERR_INVALPARAM) orelse return WAVERR_BADFORMAT;
    if (waveOutGetNumDevs() == 0) return MMSYSERR_NODRIVER;
    if (flags & WAVE_FORMAT_QUERY != 0) return MMSYSERR_NOERROR;
    const o = out orelse return MMSYSERR_INVALPARAM;
    const handle = zdos.table().sound.open(fmt.rate, fmt.channels, fmt.outBits());
    if (handle < 0) return MMSYSERR_ALLOCATED;
    const d = a.create(Device) catch {
        zdos.table().sound.close(handle, true);
        return MMSYSERR_NOMEM;
    };
    d.* = .{ .format = fmt, .handle = handle, .callback = callback, .instance = instance, .kind = flags, .wake = K().CreateEventW(null, 0, 0, null) };
    d.thread = K().CreateThread(null, 0, player, d, 0, null);
    if (d.thread == 0) {
        zdos.table().sound.close(handle, true);
        a.destroy(d);
        return MMSYSERR_NOMEM;
    }
    program_volume.track(handle);
    o.* = @intFromPtr(d);
    tell(d, WOM_OPEN, 0);
    return MMSYSERR_NOERROR;
}

fn waveOutClose(h: HANDLE) callconv(cc) MMRESULT {
    const d = deviceOf(h) orelse return MMSYSERR_INVALHANDLE;
    d.take();
    const left = d.queue.items.len;
    d.give();
    if (left > 0) return WAVERR_STILLPLAYING;
    d.closing.store(true, .release);
    _ = K().SetEvent(d.wake);
    _ = K().WaitForSingleObject(d.thread, 5000);
    _ = K().CloseHandle(d.thread);
    _ = K().CloseHandle(d.wake);
    program_volume.untrack(d.handle);
    zdos.table().sound.close(d.handle, false);
    tell(d, WOM_CLOSE, 0);
    d.magic = 0;
    d.queue.deinit(a);
    a.destroy(d);
    return MMSYSERR_NOERROR;
}

fn waveOutPrepareHeader(h: HANDLE, hdr: ?*m.WAVEHDR, _: UINT) callconv(cc) MMRESULT {
    _ = deviceOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = hdr orelse return MMSYSERR_INVALPARAM;
    p.dwFlags = (p.dwFlags | WHDR_PREPARED) & ~@as(u32, WHDR_DONE);
    return MMSYSERR_NOERROR;
}

fn waveOutUnprepareHeader(h: HANDLE, hdr: ?*m.WAVEHDR, _: UINT) callconv(cc) MMRESULT {
    _ = deviceOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = hdr orelse return MMSYSERR_INVALPARAM;
    if (p.dwFlags & WHDR_INQUEUE != 0) return WAVERR_STILLPLAYING;
    p.dwFlags &= ~@as(u32, WHDR_PREPARED);
    return MMSYSERR_NOERROR;
}

fn waveOutWrite(h: HANDLE, hdr: ?*m.WAVEHDR, _: UINT) callconv(cc) MMRESULT {
    const d = deviceOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = hdr orelse return MMSYSERR_INVALPARAM;
    if (p.dwFlags & WHDR_PREPARED == 0) return WAVERR_UNPREPARED;
    if (p.dwFlags & WHDR_INQUEUE != 0) return WAVERR_STILLPLAYING;
    p.dwFlags = (p.dwFlags | WHDR_INQUEUE) & ~@as(u32, WHDR_DONE);
    d.take();
    d.queue.append(a, p) catch {
        d.give();
        p.dwFlags &= ~@as(u32, WHDR_INQUEUE);
        return MMSYSERR_NOMEM;
    };
    d.give();
    _ = K().SetEvent(d.wake);
    return MMSYSERR_NOERROR;
}

// Every buffer done at once, what the card has queued dropped
fn waveOutReset(h: HANDLE) callconv(cc) MMRESULT {
    const d = deviceOf(h) orelse return MMSYSERR_INVALHANDLE;
    d.take();
    var gone: std.ArrayListUnmanaged(*m.WAVEHDR) = .empty;
    defer gone.deinit(a);
    gone.appendSlice(a, d.queue.items) catch {};
    d.queue.clearRetainingCapacity();
    d.give();
    program_volume.untrack(d.handle);
    zdos.table().sound.close(d.handle, true);
    d.handle = zdos.table().sound.open(d.format.rate, d.format.channels, d.format.outBits());
    program_volume.track(d.handle);
    d.written = 0;
    d.paused.store(false, .release);
    for (gone.items) |p| {
        p.dwFlags = (p.dwFlags | WHDR_DONE) & ~@as(u32, WHDR_INQUEUE);
        tell(d, WOM_DONE, @intFromPtr(p));
    }
    return MMSYSERR_NOERROR;
}

fn waveOutPause(h: HANDLE) callconv(cc) MMRESULT {
    const d = deviceOf(h) orelse return MMSYSERR_INVALHANDLE;
    d.paused.store(true, .release);
    return MMSYSERR_NOERROR;
}

fn waveOutRestart(h: HANDLE) callconv(cc) MMRESULT {
    const d = deviceOf(h) orelse return MMSYSERR_INVALHANDLE;
    d.paused.store(false, .release);
    _ = K().SetEvent(d.wake);
    return MMSYSERR_NOERROR;
}

fn waveOutBreakLoop(h: HANDLE) callconv(cc) MMRESULT {
    _ = deviceOf(h) orelse return MMSYSERR_INVALHANDLE;
    return MMSYSERR_NOERROR;
}

// Played: written less what the card still has queued
fn waveOutGetPosition(h: HANDLE, t: ?*m.MMTIME, _: UINT) callconv(cc) MMRESULT {
    const d = deviceOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = t orelse return MMSYSERR_INVALPARAM;
    const queued = zdos.table().sound.queued(d.handle);
    const out_bytes = d.written -| queued;
    const frame: u64 = d.format.channels * (d.format.outBits() / 8);
    const frames = out_bytes / frame;
    switch (p.wType) {
        TIME_SAMPLES => p.u = @truncate(frames),
        TIME_MS => p.u = @truncate(frames * 1000 / d.format.rate),
        else => {
            p.wType = TIME_BYTES;
            p.u = @truncate(frames * d.format.channels * (d.format.bits / 8));
        },
    }
    return MMSYSERR_NOERROR;
}

// The program volume (winmm/volume.zig), whatever the handle
fn waveOutSetVolume(_: HANDLE, v: u32) callconv(cc) MMRESULT {
    if (waveOutGetNumDevs() == 0) return MMSYSERR_NODRIVER;
    program_volume.set(v);
    return MMSYSERR_NOERROR;
}

fn waveOutGetVolume(_: HANDLE, out: ?*u32) callconv(cc) MMRESULT {
    const o = out orelse return MMSYSERR_INVALPARAM;
    if (waveOutGetNumDevs() == 0) return MMSYSERR_NODRIVER;
    o.* = program_volume.get();
    return MMSYSERR_NOERROR;
}

fn errorText(e: MMRESULT) []const u8 {
    return switch (e) {
        MMSYSERR_NOERROR => "The command was successful.",
        MMSYSERR_BADDEVICEID => "The device does not exist.",
        MMSYSERR_ALLOCATED => "The device is in use by another program.",
        MMSYSERR_INVALHANDLE => "The handle is not valid.",
        MMSYSERR_NODRIVER => "There is no sound card.",
        MMSYSERR_NOMEM => "Out of memory.",
        WAVERR_BADFORMAT => "The sound format is not supported.",
        WAVERR_STILLPLAYING => "The buffers are still playing.",
        WAVERR_UNPREPARED => "The buffer was not prepared.",
        else => "Unknown error.",
    };
}

fn waveOutGetErrorTextW(e: MMRESULT, out: ?[*]u16, n: UINT) callconv(cc) MMRESULT {
    const o = out orelse return MMSYSERR_INVALPARAM;
    if (n == 0) return MMSYSERR_INVALPARAM;
    const k = w.toWide(errorText(e), o[0 .. n - 1]);
    o[k] = 0;
    return MMSYSERR_NOERROR;
}

fn waveOutGetErrorTextA(e: MMRESULT, out: ?[*]u8, n: UINT) callconv(cc) MMRESULT {
    const o = out orelse return MMSYSERR_INVALPARAM;
    if (n == 0) return MMSYSERR_INVALPARAM;
    const t = errorText(e);
    const k = @min(t.len, n - 1);
    @memcpy(o[0..k], t[0..k]);
    o[k] = 0;
    return MMSYSERR_NOERROR;
}

fn waveOutGetID(h: HANDLE, id: ?*UINT) callconv(cc) MMRESULT {
    _ = deviceOf(h) orelse return MMSYSERR_INVALHANDLE;
    (id orelse return MMSYSERR_INVALPARAM).* = 0;
    return MMSYSERR_NOERROR;
}

fn waveOutMessage(_: HANDLE, _: UINT, _: usize, _: usize) callconv(cc) MMRESULT {
    return MMSYSERR_NOTSUPPORTED;
}

// PLAYSOUND: a .wav (a file, memory, a WAVE resource), at once or
// while the program goes on; PlaySound(NULL) stops it

const SND_ASYNC = 0x0001;
const SND_NODEFAULT = 0x0002;
const SND_MEMORY = 0x0004;
const SND_LOOP = 0x0008;
const SND_NOSTOP = 0x0010;
const SND_PURGE = 0x0040;
const SND_ALIAS = 0x00010000;
const SND_FILENAME = 0x00020000;
const SND_RESOURCE = 0x00040004;

const Wave = struct { format: Format, data: []const u8 };

// RIFF WAVE: "fmt " and "data"
fn parse(img: []const u8) ?Wave {
    if (img.len < 12 or !std.mem.eql(u8, img[0..4], "RIFF") or !std.mem.eql(u8, img[8..12], "WAVE")) return null;
    var at: usize = 12;
    var format: ?Format = null;
    while (at + 8 <= img.len) {
        const id = img[at..][0..4];
        const size = std.mem.readInt(u32, img[at + 4 ..][0..4], .little);
        const body = img[at + 8 .. @min(img.len, at + 8 + size)];
        if (std.mem.eql(u8, id, "fmt ") and body.len >= 16) {
            format = formatOf(@ptrCast(body.ptr));
        } else if (std.mem.eql(u8, id, "data")) {
            return .{ .format = format orelse return null, .data = body };
        }
        at += 8 + size + (size & 1);
    }
    return null;
}

// Which sound plays (stopped: a new number)
var playing: std.atomic.Value(u32) = .init(0);
var owned: ?[]u8 = null; // a file's bytes, ours

const Play = struct { wave: Wave, loop: bool, ticket: u32 };

fn play(p: *Play) void {
    const handle = zdos.table().sound.open(p.wave.format.rate, p.wave.format.channels, p.wave.format.outBits());
    if (handle < 0) return;
    program_volume.track(handle);
    defer program_volume.untrack(handle);
    while (true) {
        var at: usize = 0;
        while (at < p.wave.data.len) {
            if (playing.load(.acquire) != p.ticket) {
                zdos.table().sound.close(handle, true);
                return;
            }
            const end = @min(at + 16384, p.wave.data.len);
            writeSamples(handle, p.wave.format, p.wave.data[at..end]);
            at = end;
        }
        if (!p.loop) break;
    }
    // played out before the sound ends (or stopped):
    while (zdos.table().sound.queued(handle) > 0 and playing.load(.acquire) == p.ticket) K().Sleep(20);
    zdos.table().sound.close(handle, playing.load(.acquire) != p.ticket);
}

fn playThread(p: ?*anyopaque) callconv(cc) u32 {
    const pl: *Play = @ptrCast(@alignCast(p.?));
    play(pl);
    a.destroy(pl);
    return 0;
}

fn playSound(img: ?[]const u8, flags: u32) BOOL {
    const ticket = playing.fetchAdd(1, .acq_rel) + 1;
    const bytes = img orelse return 1; // stopped
    const wave = parse(bytes) orelse return 0;
    if (flags & SND_ASYNC == 0) {
        var p: Play = .{ .wave = wave, .loop = false, .ticket = ticket };
        play(&p);
        return 1;
    }
    const p = a.create(Play) catch return 0;
    p.* = .{ .wave = wave, .loop = flags & SND_LOOP != 0, .ticket = ticket };
    const t = K().CreateThread(null, 0, playThread, p, 0, null);
    if (t == 0) {
        a.destroy(p);
        return 0;
    }
    _ = K().CloseHandle(t);
    return 1;
}

pub fn readFile(path: []const u8) ?[]u8 {
    const f = zdos.open(path, .read) catch return null;
    defer f.close();
    const size = f.size() catch return null;
    if (size > 64 << 20) return null;
    const buf = a.alloc(u8, @intCast(size)) catch return null;
    if ((f.read(buf) catch 0) != buf.len) {
        a.free(buf);
        return null;
    }
    return buf;
}

fn soundOf(name: usize, module: HANDLE, flags: u32, wide: bool) ?[]const u8 {
    if (flags & SND_MEMORY != 0) {
        const p: [*]const u8 = @ptrFromInt(name);
        const size = std.mem.readInt(u32, p[4..8], .little);
        return p[0 .. @as(usize, size) + 8];
    }
    if (flags & SND_RESOURCE == SND_RESOURCE) {
        const kind = [_:0]u16{ 'W', 'A', 'V', 'E' };
        var nb: [128]u16 = undefined;
        const res_name: usize = if (name < 0x10000 or wide) name else blk: {
            const k = w.toWide(std.mem.span(@as([*:0]const u8, @ptrFromInt(name))), nb[0..127]);
            nb[k] = 0;
            break :blk @intFromPtr(&nb);
        };
        const r = K().FindResourceW(module, @ptrFromInt(res_name), &kind);
        if (r == 0) return null;
        const p: [*]const u8 = @ptrCast(K().LockResource(K().LoadResource(module, r)) orelse return null);
        return p[0..K().SizeofResource(module, r)];
    }
    // a file (or an alias: system sounds aren't here):
    if (flags & SND_ALIAS != 0) return null;
    var pb: [600]u8 = undefined;
    const path = if (wide) w.fromWide(@ptrFromInt(name), -1, &pb) else std.mem.span(@as([*:0]const u8, @ptrFromInt(name)));
    if (owned) |o| {
        // the last file's bytes: stop it first:
        _ = playing.fetchAdd(1, .acq_rel);
        K().Sleep(30);
        a.free(o);
        owned = null;
    }
    owned = readFile(path);
    return owned;
}

fn PlaySoundW(name: ?[*:0]const u16, module: HANDLE, flags: u32) callconv(cc) BOOL {
    if (name == null or flags & SND_PURGE != 0) return playSound(null, flags);
    const img = soundOf(@intFromPtr(name.?), module, flags, true) orelse return @intFromBool(flags & SND_ALIAS != 0 and flags & SND_NODEFAULT != 0);
    return playSound(img, flags);
}

fn PlaySoundA(name: ?[*:0]const u8, module: HANDLE, flags: u32) callconv(cc) BOOL {
    if (name == null or flags & SND_PURGE != 0) return playSound(null, flags);
    const img = soundOf(@intFromPtr(name.?), module, flags, false) orelse return @intFromBool(flags & SND_ALIAS != 0 and flags & SND_NODEFAULT != 0);
    return playSound(img, flags);
}

fn sndPlaySoundW(name: ?[*:0]const u16, flags: u32) callconv(cc) BOOL {
    // sndPlaySound's flags: SND_ASYNC, SND_LOOP, SND_MEMORY as PlaySound's:
    return PlaySoundW(name, 0, (flags & 0xFF) | (if (flags & SND_MEMORY == 0) @as(u32, SND_FILENAME) else 0));
}

pub fn sndPlaySoundA(name: ?[*:0]const u8, flags: u32) callconv(cc) BOOL {
    return PlaySoundA(name, 0, (flags & 0xFF) | (if (flags & SND_MEMORY == 0) @as(u32, SND_FILENAME) else 0));
}

// NO RECORDING, MIDI IN, MIXERS, JOYSTICKS, AUX DEVICES (absent.zig)

pub fn waveInGetErrorTextA(e: MMRESULT, out: ?[*]u8, n: UINT) callconv(cc) MMRESULT {
    return waveOutGetErrorTextA(e, out, n);
}

pub fn waveInGetErrorTextW(e: MMRESULT, out: ?[*]u16, n: UINT) callconv(cc) MMRESULT {
    return waveOutGetErrorTextW(e, out, n);
}

fn waveInGetNumDevs() callconv(cc) UINT {
    return 0;
}

fn waveInOpen(out: ?*HANDLE, _: UINT, _: ?*const anyopaque, _: usize, _: usize, _: u32) callconv(cc) MMRESULT {
    if (out) |o| o.* = 0;
    return MMSYSERR_BADDEVICEID;
}

fn waveInClose(_: HANDLE) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

fn waveInPrepareHeader(_: HANDLE, _: ?*m.WAVEHDR, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

fn waveInUnprepareHeader(_: HANDLE, _: ?*m.WAVEHDR, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

fn waveInAddBuffer(_: HANDLE, _: ?*m.WAVEHDR, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

fn waveInStart(_: HANDLE) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

fn waveInStop(_: HANDLE) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

fn waveInReset(_: HANDLE) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

fn waveInGetDevCapsW(_: usize, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_BADDEVICEID;
}

// No recording devices (waveInGetNumDevs is 0), either form
fn waveInGetDevCapsA(id: usize, out: ?*anyopaque, size: UINT) callconv(cc) MMRESULT {
    return waveInGetDevCapsW(id, out, size);
}

fn midiInGetNumDevs() callconv(cc) UINT {
    return 0;
}

fn mixerGetNumDevs() callconv(cc) UINT {
    return 0;
}

fn mixerOpen(out: ?*HANDLE, _: UINT, _: usize, _: usize, _: u32) callconv(cc) MMRESULT {
    if (out) |o| o.* = 0;
    return MMSYSERR_NODRIVER;
}

fn mixerClose(_: HANDLE) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

fn mixerGetDevCapsA(_: usize, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_BADDEVICEID;
}

fn mixerGetLineInfoA(_: HANDLE, _: ?*anyopaque, _: u32) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

fn mixerGetLineControlsA(_: HANDLE, _: ?*anyopaque, _: u32) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

fn mixerGetControlDetailsA(_: HANDLE, _: ?*anyopaque, _: u32) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

fn mixerSetControlDetails(_: HANDLE, _: ?*anyopaque, _: u32) callconv(cc) MMRESULT {
    return MMSYSERR_INVALHANDLE;
}

fn joyGetNumDevs() callconv(cc) UINT {
    return 0;
}

fn joyGetDevCapsA(_: usize, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_NODRIVER;
}

fn joyGetDevCapsW(_: usize, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_NODRIVER;
}

fn joyGetPos(_: UINT, _: ?*anyopaque) callconv(cc) MMRESULT {
    return JOYERR_UNPLUGGED;
}

fn joyGetPosEx(_: UINT, _: ?*anyopaque) callconv(cc) MMRESULT {
    return JOYERR_UNPLUGGED;
}

fn auxGetNumDevs() callconv(cc) UINT {
    return 0;
}

fn auxGetDevCapsA(_: usize, _: ?*anyopaque, _: UINT) callconv(cc) MMRESULT {
    return MMSYSERR_BADDEVICEID;
}

fn auxSetVolume(_: UINT, _: u32) callconv(cc) MMRESULT {
    return MMSYSERR_BADDEVICEID;
}

fn mciGetErrorStringW(e: u32, out: ?[*]u16, n: UINT) callconv(cc) BOOL {
    const t = absent.mciText(e) orelse return 0;
    const o = out orelse return 0;
    if (n == 0) return 0;
    const k = w.toWide(t, o[0 .. n - 1]);
    o[k] = 0;
    return 1;
}

// MMIO: RIFF chunks read and written in files (and memory,
// FOURCC_MEM), buffered with MMIO_ALLOCBUF or mmioSetBuffer;
// the buffer open to the program (mmioGetInfo, mmioAdvance);
// a program's own I/O procedure (pIOProc, or installed by FOURCC).
// Names' "+" I/O procedure suffixes aren't looked at.

const MMIOERR_FILENOTFOUND = 257;
const MMIOERR_OUTOFMEMORY = 258;
const MMIOERR_CANNOTOPEN = 259;
const MMIOERR_CANNOTREAD = 261;
const MMIOERR_CANNOTWRITE = 262;
const MMIOERR_CANNOTSEEK = 263;
const MMIOERR_CANNOTEXPAND = 264;
const MMIOERR_CHUNKNOTFOUND = 265;
const MMIOERR_UNBUFFERED = 266;
const MMIO_WRITE = 0x1;
const MMIO_READWRITE = 0x2;
const MMIO_PARSE = 0x100;
const MMIO_DELETE = 0x200;
const MMIO_CREATE = 0x1000;
const MMIO_EXIST = 0x4000;
const MMIO_ALLOCBUF = 0x10000;
const MMIO_TOUPPER = 0x10;
const MMIO_FINDCHUNK = 0x10;
const MMIO_FINDRIFF = 0x20;
const MMIO_FINDLIST = 0x40;
const MMIO_CREATERIFF = 0x20;
const MMIO_CREATELIST = 0x40;
const MMIO_EMPTYBUF = 0x10;
const MMIO_DIRTY = 0x10000000;
const MMIO_INSTALLPROC = 0x10000;
const MMIO_REMOVEPROC = 0x20000;
const MMIO_FINDPROC = 0x40000;
const MMIO_DEFAULTBUFFER = 8192;
const MMIOM_READ = 0;
const MMIOM_WRITE = 1;
const MMIOM_SEEK = 2;
const MMIOM_OPEN = 3;
const MMIOM_CLOSE = 4;
const MMIOM_WRITEFLUSH = 5;
const MMIOM_RENAME = 6;

fn fourcc(s: *const [4]u8) u32 {
    return std.mem.readInt(u32, s, .little);
}

const FOURCC_RIFF = fourcc("RIFF");
const FOURCC_LIST = fourcc("LIST");
const FOURCC_MEM = fourcc("MEM ");
const FOURCC_DOS = fourcc("DOS ");

const MMIOINFO = m.MMIOINFO;
const MMCKINFO = m.MMCKINFO;
const IOProc = m.IOPROC;

const mmio_tag: u32 = 0x4F494D4D; // "MMIO"

const Mmio = struct {
    tag: u32 = mmio_tag,
    flags: u32 = 0,
    file: ?zdos.File = null,
    mem: ?[]u8 = null, // FOURCC_MEM's buffer
    pos: u64 = 0,
    // a program's I/O procedure, and the MMIOINFO its state is in:
    proc: ?IOProc = null,
    fcc: u32 = FOURCC_DOS,
    pinfo: MMIOINFO = std.mem.zeroes(MMIOINFO),
    // the buffer: the file's bytes from buf_off, filled of them read
    // (or written), the position at next; valid: it is where pos is
    buf: []u8 = &.{},
    own: bool = false,
    buf_off: u64 = 0,
    next: usize = 0,
    filled: usize = 0,
    dirty: bool = false,
    valid: bool = false,
};

fn mmioOf(h: usize) ?*Mmio {
    if (h == 0) return null;
    const x: *Mmio = @ptrFromInt(h);
    return if (x.tag == mmio_tag) x else null;
}

fn mmioFail(info: ?*MMIOINFO, e: UINT) usize {
    if (info) |i| i.wErrorRet = e;
    return 0;
}

// RAW I/O AT pos: the file, the memory, or the program's procedure

fn procSeek(x: *Mmio) bool {
    if (x.pinfo.lDiskOffset == x.pos) return true;
    return x.proc.?(&x.pinfo, MMIOM_SEEK, @intCast(x.pos), 0) >= 0;
}

fn rawRead(x: *Mmio, o: []u8) ?usize {
    if (x.proc) |p| {
        if (!procSeek(x)) return null;
        const r = p(&x.pinfo, MMIOM_READ, @bitCast(@intFromPtr(o.ptr)), @intCast(o.len));
        if (r < 0) return null;
        x.pos += @intCast(r);
        return @intCast(r);
    }
    if (x.file) |f| {
        f.seek(x.pos) catch return null;
        const got = f.read(o) catch return null;
        x.pos += got;
        return got;
    }
    const mem = x.mem.?;
    const start = @min(x.pos, mem.len);
    const k = @min(o.len, mem.len - start);
    @memcpy(o[0..k], mem[@intCast(start)..][0..k]);
    x.pos = start + k;
    return k;
}

fn rawWrite(x: *Mmio, d: []const u8) ?usize {
    if (x.proc) |p| {
        if (!procSeek(x)) return null;
        const r = p(&x.pinfo, MMIOM_WRITE, @bitCast(@intFromPtr(d.ptr)), @intCast(d.len));
        if (r < 0) return null;
        x.pos += @intCast(r);
        return @intCast(r);
    }
    if (x.file) |f| {
        f.seek(x.pos) catch return null;
        const put = f.write(d) catch return null;
        x.pos += put;
        return put;
    }
    // a memory file doesn't grow:
    const mem = x.mem.?;
    if (x.pos + d.len > mem.len) return null;
    @memcpy(mem[@intCast(x.pos)..][0..d.len], d);
    x.pos += d.len;
    return d.len;
}

fn rawEnd(x: *Mmio) ?u64 {
    if (x.proc) |p| {
        const end = p(&x.pinfo, MMIOM_SEEK, 0, 2);
        if (end < 0) return null;
        return @intCast(end);
    }
    if (x.file) |f| return f.size() catch null;
    return x.mem.?.len;
}

// THE BUFFER

// Its changed bytes written out
fn flush(x: *Mmio) bool {
    if (!x.dirty or x.mem != null) return true;
    const back = x.pos;
    defer x.pos = back;
    x.pos = x.buf_off;
    const n = rawWrite(x, x.buf[0..x.filled]) orelse return false;
    if (n != x.filled) return false;
    x.dirty = false;
    return true;
}

// Before raw I/O: flushed, and no longer where pos is
fn sync(x: *Mmio) bool {
    const ok = flush(x);
    x.valid = false;
    return ok;
}

// The buffer at pos, read from there when reading
fn place(x: *Mmio, read: bool) bool {
    x.buf_off = x.pos;
    x.next = 0;
    x.filled = 0;
    x.valid = true;
    if (!read) return true;
    const got = rawRead(x, x.buf) orelse 0;
    x.pos = x.buf_off;
    x.filled = got;
    return true;
}

fn buffered(x: *const Mmio) bool {
    return x.buf.len > 0 or x.mem != null;
}

fn setBuffer(x: *Mmio, given: ?[*]u8, size: usize) bool {
    if (!sync(x)) return false;
    if (x.own) a.free(x.buf);
    x.buf = &.{};
    x.own = false;
    if (size == 0) return true;
    if (given) |u| {
        x.buf = u[0..size];
        return true;
    }
    x.buf = a.alloc(u8, size) catch return false;
    x.own = true;
    return true;
}

// OPENING, CLOSING

const Installed = struct { fcc: u32, proc: IOProc };
var installed: [8]?Installed = @splat(null);

fn procFor(fcc: u32) ?IOProc {
    for (installed[0..]) |e| if (e) |i| if (i.fcc == fcc) return i.proc;
    return null;
}

fn mmioOpen(path: []const u8, info: ?*MMIOINFO, flags: u32) usize {
    var proc: ?IOProc = null;
    var fcc: u32 = FOURCC_DOS;
    if (info) |i| {
        i.wErrorRet = 0;
        if (i.fccIOProc == FOURCC_MEM or (path.len == 0 and i.pchBuffer != null)) {
            const x = a.create(Mmio) catch return mmioFail(info, MMIOERR_OUTOFMEMORY);
            const mem = (i.pchBuffer orelse {
                a.destroy(x);
                return mmioFail(info, MMIOERR_CANNOTOPEN);
            })[0..@intCast(@max(i.cchBuffer, 0))];
            x.* = .{ .flags = flags, .mem = mem, .fcc = FOURCC_MEM };
            return @intFromPtr(x);
        }
        if (i.pIOProc != 0) {
            proc = @ptrFromInt(i.pIOProc);
            fcc = i.fccIOProc;
        } else if (i.fccIOProc != 0 and i.fccIOProc != FOURCC_DOS) {
            proc = procFor(i.fccIOProc) orelse return mmioFail(info, MMIOERR_CANNOTOPEN);
            fcc = i.fccIOProc;
        }
    }
    if (proc) |p| return openProc(p, fcc, path, info, flags);
    if (flags & MMIO_PARSE != 0) return mmioFail(info, MMIOERR_CANNOTOPEN);
    if (flags & MMIO_DELETE != 0) {
        zdos.delete(path) catch return mmioFail(info, MMIOERR_FILENOTFOUND);
        return 1;
    }
    if (flags & MMIO_EXIST != 0) {
        _ = zdos.stat(path) catch return mmioFail(info, MMIOERR_FILENOTFOUND);
        return 1;
    }
    const mode: zdos.OpenMode = if (flags & MMIO_READWRITE != 0) .update else if (flags & MMIO_WRITE != 0) .write else .read;
    if (flags & MMIO_CREATE == 0 and mode != .read) _ = zdos.stat(path) catch return mmioFail(info, MMIOERR_FILENOTFOUND);
    const f = zdos.open(path, if (flags & MMIO_CREATE != 0 and mode == .read) .write else mode) catch
        return mmioFail(info, if (mode == .read) MMIOERR_FILENOTFOUND else MMIOERR_CANNOTOPEN);
    if (flags & MMIO_CREATE != 0) f.setSize(0) catch {};
    const x = a.create(Mmio) catch {
        f.close();
        return mmioFail(info, MMIOERR_OUTOFMEMORY);
    };
    x.* = .{ .flags = flags, .file = f };
    if (!bufferAtOpen(x, info, flags)) {
        f.close();
        a.destroy(x);
        return mmioFail(info, MMIOERR_OUTOFMEMORY);
    }
    return @intFromPtr(x);
}

// MMIO_ALLOCBUF: a buffer of cchBuffer (default 8 KB), or the
// program's pchBuffer if given
fn bufferAtOpen(x: *Mmio, info: ?*MMIOINFO, flags: u32) bool {
    const i = info orelse return if (flags & MMIO_ALLOCBUF != 0) setBuffer(x, null, MMIO_DEFAULTBUFFER) else true;
    const size: usize = if (i.cchBuffer > 0) @intCast(i.cchBuffer) else MMIO_DEFAULTBUFFER;
    if (i.pchBuffer != null and i.cchBuffer > 0) return setBuffer(x, i.pchBuffer, size);
    if (flags & MMIO_ALLOCBUF != 0) return setBuffer(x, null, size);
    return true;
}

fn openProc(p: IOProc, fcc: u32, path: []const u8, info: ?*MMIOINFO, flags: u32) usize {
    const x = a.create(Mmio) catch return mmioFail(info, MMIOERR_OUTOFMEMORY);
    x.* = .{ .flags = flags, .proc = p, .fcc = fcc };
    if (info) |i| x.pinfo.adwInfo = i.adwInfo;
    x.pinfo.dwFlags = flags & ~@as(u32, MMIO_ALLOCBUF);
    x.pinfo.fccIOProc = fcc;
    x.pinfo.pIOProc = @intFromPtr(p);
    x.pinfo.hmmio = @intFromPtr(x);
    var name: [600]u8 = undefined;
    const n = @min(path.len, name.len - 1);
    @memcpy(name[0..n], path[0..n]);
    name[n] = 0;
    const r = p(&x.pinfo, MMIOM_OPEN, @bitCast(@intFromPtr(&name)), 0);
    if (r != 0) {
        a.destroy(x);
        return mmioFail(info, @intCast(r & 0xFFFF));
    }
    x.pos = @intCast(@max(x.pinfo.lDiskOffset, 0));
    if (!bufferAtOpen(x, info, flags)) {
        _ = p(&x.pinfo, MMIOM_CLOSE, 0, 0);
        a.destroy(x);
        return mmioFail(info, MMIOERR_OUTOFMEMORY);
    }
    return @intFromPtr(x);
}

fn mmioOpenA(name: ?[*:0]const u8, info: ?*MMIOINFO, flags: u32) callconv(cc) usize {
    return mmioOpen(if (name) |n| std.mem.span(n) else "", info, flags);
}

fn mmioOpenW(name: ?[*:0]const u16, info: ?*MMIOINFO, flags: u32) callconv(cc) usize {
    var b: [600]u8 = undefined;
    return mmioOpen(if (name) |n| w.fromWide(n, -1, &b) else "", info, flags);
}

fn mmioClose(h: usize, flags: UINT) callconv(cc) MMRESULT {
    const x = mmioOf(h) orelse return MMSYSERR_INVALHANDLE;
    const ok = flush(x);
    if (x.own) a.free(x.buf);
    if (x.proc) |p| _ = p(&x.pinfo, MMIOM_CLOSE, @intCast(flags), 0);
    if (x.file) |f| f.close();
    x.tag = 0;
    a.destroy(x);
    return if (ok) MMSYSERR_NOERROR else MMIOERR_CANNOTWRITE;
}

// READING, WRITING, SEEKING (through the buffer's file position)

fn mmioRead(h: usize, out: ?[*]u8, n: i32) callconv(cc) i32 {
    const x = mmioOf(h) orelse return -1;
    if (n <= 0) return 0;
    const o = (out orelse return -1)[0..@intCast(n)];
    if (!sync(x)) return -1;
    return @intCast(rawRead(x, o) orelse return -1);
}

fn mmioWrite(h: usize, data: ?[*]const u8, n: i32) callconv(cc) i32 {
    const x = mmioOf(h) orelse return -1;
    if (n <= 0) return 0;
    const d = (data orelse return -1)[0..@intCast(n)];
    if (!sync(x)) return -1;
    return @intCast(rawWrite(x, d) orelse return -1);
}

// SEEK_SET 0, SEEK_CUR 1, SEEK_END 2; the new position or -1
fn mmioSeek(h: usize, off: i32, origin: i32) callconv(cc) i32 {
    const x = mmioOf(h) orelse return -1;
    if (!sync(x)) return -1;
    const base: i64 = switch (origin) {
        0 => 0,
        1 => @intCast(x.pos),
        2 => @intCast(rawEnd(x) orelse return -1),
        else => return -1,
    };
    const to = base + off;
    if (to < 0 or to > std.math.maxInt(i32)) return -1;
    x.pos = @intCast(to);
    return @intCast(to);
}

// THE BUFFER OPEN TO THE PROGRAM: pchNext up to pchEndRead read,
// up to pchEndWrite to write (MMIO_DIRTY then), mmioAdvance for more

fn infoOf(x: *Mmio, h: usize, out: *MMIOINFO) void {
    out.* = x.pinfo;
    out.dwFlags = x.flags & ~@as(u32, MMIO_ALLOCBUF) | @as(u32, if (x.dirty) MMIO_DIRTY else 0);
    out.fccIOProc = x.fcc;
    out.pIOProc = if (x.proc) |p| @intFromPtr(p) else 0;
    out.wErrorRet = 0;
    out.hmmio = h;
    if (x.mem) |mem| {
        const p = mem.ptr;
        out.cchBuffer = @intCast(mem.len);
        out.pchBuffer = p;
        out.pchNext = p + @min(x.pos, mem.len);
        out.pchEndRead = p + mem.len;
        out.pchEndWrite = p + mem.len;
        out.lBufOffset = 0;
        out.lDiskOffset = @intCast(mem.len);
        return;
    }
    if (x.buf.len == 0) {
        out.cchBuffer = 0;
        out.pchBuffer = null;
        out.pchNext = null;
        out.pchEndRead = null;
        out.pchEndWrite = null;
        out.lBufOffset = @intCast(x.pos);
        out.lDiskOffset = @intCast(x.pos);
        return;
    }
    const p = x.buf.ptr;
    out.cchBuffer = @intCast(x.buf.len);
    out.pchBuffer = p;
    out.pchNext = p + x.next;
    out.pchEndRead = p + x.filled;
    out.pchEndWrite = p + x.buf.len;
    out.lBufOffset = @intCast(x.buf_off);
    out.lDiskOffset = @intCast(x.buf_off + x.filled);
}

fn mmioGetInfo(h: usize, info: ?*MMIOINFO, _: UINT) callconv(cc) MMRESULT {
    const x = mmioOf(h) orelse return MMSYSERR_INVALHANDLE;
    const o = info orelse return MMSYSERR_INVALPARAM;
    if (x.buf.len > 0 and !x.valid) _ = place(x, x.flags & (MMIO_WRITE | MMIO_READWRITE) != MMIO_WRITE);
    infoOf(x, h, o);
    return MMSYSERR_NOERROR;
}

// The program's pchNext and MMIO_DIRTY taken back
fn takeInfo(x: *Mmio, i: *const MMIOINFO) void {
    x.pinfo.adwInfo = i.adwInfo;
    if (x.mem) |mem| {
        if (i.pchNext) |n| x.pos = @min(@intFromPtr(n) -| @intFromPtr(mem.ptr), mem.len);
        return;
    }
    if (x.buf.len == 0 or !x.valid) return;
    if (i.pchNext) |n| x.next = @min(@intFromPtr(n) -| @intFromPtr(x.buf.ptr), x.buf.len);
    if (i.pchEndRead) |e| x.filled = @max(x.filled, @min(@intFromPtr(e) -| @intFromPtr(x.buf.ptr), x.buf.len));
    if (i.dwFlags & MMIO_DIRTY != 0) {
        x.dirty = true;
        x.filled = @max(x.filled, x.next);
    }
    x.pos = x.buf_off + x.next;
}

fn mmioSetInfo(h: usize, info: ?*const MMIOINFO, _: UINT) callconv(cc) MMRESULT {
    const x = mmioOf(h) orelse return MMSYSERR_INVALHANDLE;
    takeInfo(x, info orelse return MMSYSERR_INVALPARAM);
    return MMSYSERR_NOERROR;
}

// The buffer written out if changed, then the next part of the file
// in it (MMIO_READ: read; MMIO_WRITE: empty, to fill)
fn mmioAdvance(h: usize, info: ?*MMIOINFO, flags: UINT) callconv(cc) MMRESULT {
    const x = mmioOf(h) orelse return MMSYSERR_INVALHANDLE;
    if (!buffered(x)) return MMIOERR_UNBUFFERED;
    if (info) |i| takeInfo(x, i);
    if (x.mem) |mem| {
        if (flags & MMIO_WRITE != 0 and x.pos >= mem.len) return MMIOERR_CANNOTEXPAND;
    } else {
        if (!x.valid) _ = place(x, false);
        if (!flush(x)) return MMIOERR_CANNOTWRITE;
        x.pos = x.buf_off + x.next;
        _ = place(x, flags & MMIO_WRITE == 0);
    }
    if (info) |i| infoOf(x, h, i);
    return MMSYSERR_NOERROR;
}

// MMIO_EMPTYBUF: the buffer emptied too
fn mmioFlush(h: usize, flags: UINT) callconv(cc) MMRESULT {
    const x = mmioOf(h) orelse return MMSYSERR_INVALHANDLE;
    if (!flush(x)) return MMIOERR_CANNOTWRITE;
    if (flags & MMIO_EMPTYBUF != 0) x.valid = false;
    return MMSYSERR_NOERROR;
}

// size 0: unbuffered; buffer null: one of mmio's own
fn mmioSetBuffer(h: usize, buffer: ?[*]u8, size: i32, _: UINT) callconv(cc) MMRESULT {
    const x = mmioOf(h) orelse return MMSYSERR_INVALHANDLE;
    if (x.mem != null or size < 0) return MMSYSERR_INVALPARAM;
    if (!setBuffer(x, buffer, @intCast(size))) return MMIOERR_OUTOFMEMORY;
    return MMSYSERR_NOERROR;
}

// A message to its I/O procedure (built in: read, write, seek at
// the file's position, past the buffer)
fn mmioSendMessage(h: usize, msg: UINT, p1: isize, p2: isize) callconv(cc) isize {
    const x = mmioOf(h) orelse return MMSYSERR_INVALHANDLE;
    if (x.proc) |p| {
        if (!sync(x)) return -1;
        return p(&x.pinfo, msg, p1, p2);
    }
    switch (msg) {
        MMIOM_READ => return mmioRead(h, @ptrFromInt(@as(usize, @bitCast(p1))), @intCast(p2)),
        MMIOM_WRITE, MMIOM_WRITEFLUSH => return mmioWrite(h, @ptrFromInt(@as(usize, @bitCast(p1))), @intCast(p2)),
        MMIOM_SEEK => return mmioSeek(h, @intCast(p1), @intCast(p2)),
        else => return 0,
    }
}

// MMIO_INSTALLPROC, _FINDPROC, _REMOVEPROC (the built-in DOS and
// MEM procedures aren't found: they're no functions here)
fn installProc(fcc: u32, proc: ?IOProc, flags: u32) ?IOProc {
    if (flags & MMIO_INSTALLPROC != 0) {
        const p = proc orelse return null;
        for (&installed) |*e| if (e.* != null and e.*.?.fcc == fcc) {
            e.* = .{ .fcc = fcc, .proc = p };
            return p;
        };
        for (&installed) |*e| if (e.* == null) {
            e.* = .{ .fcc = fcc, .proc = p };
            return p;
        };
        return null;
    }
    for (&installed) |*e| if (e.*) |i| if (i.fcc == fcc) {
        if (flags & MMIO_REMOVEPROC != 0) {
            if (proc != null and proc.? != i.proc) return null;
            e.* = null;
        }
        return i.proc;
    };
    return null;
}

fn mmioInstallIOProcA(fcc: u32, proc: ?IOProc, flags: u32) callconv(cc) ?IOProc {
    return installProc(fcc, proc, flags);
}

fn mmioInstallIOProcW(fcc: u32, proc: ?IOProc, flags: u32) callconv(cc) ?IOProc {
    return installProc(fcc, proc, flags);
}

fn rename(from: []const u8, to: []const u8, info: ?*const MMIOINFO) MMRESULT {
    if (info) |i| if (i.pIOProc != 0 or (i.fccIOProc != 0 and i.fccIOProc != FOURCC_DOS)) {
        const p: IOProc = if (i.pIOProc != 0) @ptrFromInt(i.pIOProc) else procFor(i.fccIOProc) orelse return MMIOERR_CANNOTOPEN;
        var pi = i.*;
        var fb: [600]u8 = undefined;
        var tb: [600]u8 = undefined;
        const fz = std.fmt.bufPrintZ(&fb, "{s}", .{from}) catch return MMSYSERR_INVALPARAM;
        const tz = std.fmt.bufPrintZ(&tb, "{s}", .{to}) catch return MMSYSERR_INVALPARAM;
        return @intCast(p(&pi, MMIOM_RENAME, @bitCast(@intFromPtr(fz.ptr)), @bitCast(@intFromPtr(tz.ptr))) & 0xFFFF);
    };
    zdos.move(from, to) catch return MMIOERR_FILENOTFOUND;
    return MMSYSERR_NOERROR;
}

fn mmioRenameA(from: ?[*:0]const u8, to: ?[*:0]const u8, info: ?*const MMIOINFO, _: u32) callconv(cc) MMRESULT {
    return rename(std.mem.span(from orelse return MMSYSERR_INVALPARAM), std.mem.span(to orelse return MMSYSERR_INVALPARAM), info);
}

fn mmioRenameW(from: ?[*:0]const u16, to: ?[*:0]const u16, info: ?*const MMIOINFO, _: u32) callconv(cc) MMRESULT {
    var fb: [600]u8 = undefined;
    var tb: [600]u8 = undefined;
    return rename(w.fromWide(from orelse return MMSYSERR_INVALPARAM, -1, &fb), w.fromWide(to orelse return MMSYSERR_INVALPARAM, -1, &tb), info);
}

// CHUNKS

fn readWord(x: *Mmio) ?u32 {
    var b: [4]u8 = undefined;
    if (mmioRead(@intFromPtr(x), &b, 4) != 4) return null;
    return std.mem.readInt(u32, &b, .little);
}

// Into the next chunk, or (MMIO_FINDCHUNK / FINDRIFF / FINDLIST) the
// first of its id (and form type) within the parent; RIFF and LIST
// chunks' form type read. Data offset: after the 8-byte header
fn mmioDescend(h: usize, ck: ?*MMCKINFO, parent: ?*const MMCKINFO, flags: UINT) callconv(cc) MMRESULT {
    const x = mmioOf(h) orelse return MMSYSERR_INVALHANDLE;
    const c = ck orelse return MMSYSERR_INVALPARAM;
    if (!sync(x)) return MMIOERR_CANNOTWRITE;
    const want_id: u32 = if (flags & MMIO_FINDRIFF != 0) FOURCC_RIFF else if (flags & MMIO_FINDLIST != 0) FOURCC_LIST else c.ckid;
    const want_type = c.fccType;
    const finding = flags & (MMIO_FINDCHUNK | MMIO_FINDRIFF | MMIO_FINDLIST) != 0;
    const limit: u64 = if (parent) |p| @as(u64, p.dwDataOffset) + p.cksize else std.math.maxInt(u64);
    while (true) {
        if (x.pos + 8 > limit) return MMIOERR_CHUNKNOTFOUND;
        const id = readWord(x) orelse return MMIOERR_CHUNKNOTFOUND;
        const size = readWord(x) orelse return MMIOERR_CHUNKNOTFOUND;
        const data = x.pos;
        var kind: u32 = 0;
        if (id == FOURCC_RIFF or id == FOURCC_LIST) {
            kind = readWord(x) orelse return MMIOERR_CHUNKNOTFOUND;
        }
        const typed = flags & (MMIO_FINDRIFF | MMIO_FINDLIST) != 0;
        if (!finding or (id == want_id and (!typed or want_type == 0 or kind == want_type))) {
            c.* = .{ .ckid = id, .cksize = size, .fccType = kind, .dwDataOffset = @intCast(data), .dwFlags = 0 };
            return MMSYSERR_NOERROR;
        }
        // the next chunk, past this one's pad byte:
        x.pos = data + size + (size & 1);
    }
}

// Out of a chunk: past its data and pad byte; one made by
// mmioCreateChunk gets its size written first
fn mmioAscend(h: usize, ck: ?*MMCKINFO, _: UINT) callconv(cc) MMRESULT {
    const x = mmioOf(h) orelse return MMSYSERR_INVALHANDLE;
    const c = ck orelse return MMSYSERR_INVALPARAM;
    if (!sync(x)) return MMIOERR_CANNOTWRITE;
    if (c.dwFlags & MMIO_DIRTY != 0) {
        const size: u32 = @intCast(x.pos -| c.dwDataOffset);
        c.cksize = size;
        const back = x.pos;
        x.pos = c.dwDataOffset - 4;
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, size, .little);
        if (mmioWrite(h, &b, 4) != 4) return MMIOERR_CANNOTWRITE;
        x.pos = back;
        if (size & 1 != 0) {
            if (mmioWrite(h, &[_]u8{0}, 1) != 1) return MMIOERR_CANNOTWRITE;
        }
        c.dwFlags &= ~@as(u32, MMIO_DIRTY);
        return MMSYSERR_NOERROR;
    }
    const end = @as(u64, c.dwDataOffset) + c.cksize + (c.cksize & 1);
    if (x.mem) |mem| if (end > mem.len) return MMIOERR_CANNOTSEEK;
    x.pos = end;
    return MMSYSERR_NOERROR;
}

// A chunk's header written at the position (RIFF or LIST and the
// form type at MMIO_CREATERIFF, MMIO_CREATELIST); its size by
// mmioAscend
fn mmioCreateChunk(h: usize, ck: ?*MMCKINFO, flags: UINT) callconv(cc) MMRESULT {
    const x = mmioOf(h) orelse return MMSYSERR_INVALHANDLE;
    const c = ck orelse return MMSYSERR_INVALPARAM;
    if (!sync(x)) return MMIOERR_CANNOTWRITE;
    if (flags & MMIO_CREATERIFF != 0) c.ckid = FOURCC_RIFF;
    if (flags & MMIO_CREATELIST != 0) c.ckid = FOURCC_LIST;
    var b: [12]u8 = undefined;
    std.mem.writeInt(u32, b[0..4], c.ckid, .little);
    std.mem.writeInt(u32, b[4..8], c.cksize, .little);
    std.mem.writeInt(u32, b[8..12], c.fccType, .little);
    const typed = c.ckid == FOURCC_RIFF or c.ckid == FOURCC_LIST;
    const n: i32 = if (typed) 12 else 8;
    if (mmioWrite(h, &b, n) != n) return if (x.mem != null) MMIOERR_CANNOTEXPAND else MMIOERR_CANNOTWRITE;
    c.dwDataOffset = @intCast(x.pos - @as(u64, if (typed) 4 else 0));
    c.dwFlags = MMIO_DIRTY;
    return MMSYSERR_NOERROR;
}

// Up to 4 characters, spaces after (MMIO_TOUPPER: upper case)
fn mmioStringToFOURCCA(s: ?[*:0]const u8, flags: UINT) callconv(cc) u32 {
    var b: [4]u8 = @splat(' ');
    if (s) |p| {
        var i: usize = 0;
        while (i < 4 and p[i] != 0) : (i += 1) b[i] = if (flags & MMIO_TOUPPER != 0) std.ascii.toUpper(p[i]) else p[i];
    }
    return fourcc(&b);
}

fn mmioStringToFOURCCW(s16: ?[*:0]const u16, flags: UINT) callconv(cc) u32 {
    var b: [5]u8 = @splat(0);
    if (s16) |p| {
        var i: usize = 0;
        while (i < 4 and p[i] != 0) : (i += 1) b[i] = if (p[i] < 0x80) @intCast(p[i]) else '?';
    }
    return mmioStringToFOURCCA(@ptrCast(&b), flags);
}

// MSACM32's (acm.zig)
pub const acmFormatSuggest = acm.acmFormatSuggest;
pub const acmStreamOpen = acm.acmStreamOpen;
pub const acmStreamClose = acm.acmStreamClose;
pub const acmStreamReset = acm.acmStreamReset;
pub const acmStreamSize = acm.acmStreamSize;
pub const acmStreamPrepareHeader = acm.acmStreamPrepareHeader;
pub const acmStreamUnprepareHeader = acm.acmStreamUnprepareHeader;
pub const acmStreamConvert = acm.acmStreamConvert;
pub const acmGetVersion = acm.acmGetVersion;
pub const acmMetrics = acm.acmMetrics;
pub const acmDriverEnum = acm.acmDriverEnum;
pub const acmFormatTagDetailsA = acm.acmFormatTagDetailsA;
pub const acmFormatTagDetailsW = acm.acmFormatTagDetailsW;
pub const acmFormatDetailsA = acm.acmFormatDetailsA;
pub const acmFormatDetailsW = acm.acmFormatDetailsW;
pub const acmFormatEnumA = acm.acmFormatEnumA;
pub const acmFormatEnumW = acm.acmFormatEnumW;
pub const acmFormatTagEnumA = acm.acmFormatTagEnumA;
pub const acmFormatTagEnumW = acm.acmFormatTagEnumW;
pub const acmFilterEnumA = acm.acmFilterEnumA;
pub const acmFilterEnumW = acm.acmFilterEnumW;
pub const acmDriverOpen = acm.acmDriverOpen;
pub const acmDriverClose = acm.acmDriverClose;
pub const acmDriverID = acm.acmDriverID;
pub const acmDriverDetailsA = acm.acmDriverDetailsA;
pub const acmDriverDetailsW = acm.acmDriverDetailsW;

// MIDI OUT (midi.zig) AND MCI (mci.zig)
pub const midiOutGetNumDevs = midi.midiOutGetNumDevs;
pub const midiOutOpen = midi.midiOutOpen;
pub const midiOutClose = midi.midiOutClose;
pub const midiOutShortMsg = midi.midiOutShortMsg;
pub const midiOutGetDevCapsW = midi.midiOutGetDevCapsW;
pub const midiOutGetDevCapsA = midi.midiOutGetDevCapsA;
pub const midiOutLongMsg = midi.midiOutLongMsg;
pub const midiOutPrepareHeader = midi.midiOutPrepareHeader;
pub const midiOutUnprepareHeader = midi.midiOutUnprepareHeader;
pub const midiOutReset = midi.midiOutReset;
pub const midiOutSetVolume = midi.midiOutSetVolume;
pub const midiOutGetVolume = midi.midiOutGetVolume;
pub const midiOutGetID = midi.midiOutGetID;
pub const midiOutMessage = midi.midiOutMessage;
pub const midiStreamOpen = midi.midiStreamOpen;
pub const midiStreamClose = midi.midiStreamClose;
pub const midiStreamOut = midi.midiStreamOut;
pub const midiStreamProperty = midi.midiStreamProperty;
pub const midiStreamRestart = midi.midiStreamRestart;
pub const midiStreamPause = midi.midiStreamPause;
pub const midiStreamStop = midi.midiStreamStop;
pub const midiStreamPosition = midi.midiStreamPosition;
pub const midiOutCachePatches = midi.midiOutCachePatches;
pub const midiOutCacheDrumPatches = midi.midiOutCacheDrumPatches;
pub const mciSendCommandA = mci.mciSendCommandA;
pub const mciSendCommandW = mci.mciSendCommandW;
pub const mciSendStringA = mci.mciSendStringA;
pub const mciSendStringW = mci.mciSendStringW;
pub const mciGetDeviceIDA = mci.mciGetDeviceIDA;
pub const mciGetDeviceIDW = mci.mciGetDeviceIDW;

// ABSENT DEVICES (absent.zig)
pub const midiInOpen = absent.midiInOpen;
pub const midiInClose = absent.midiInClose;
pub const midiInReset = absent.midiInReset;
pub const midiInStart = absent.midiInStart;
pub const midiInStop = absent.midiInStop;
pub const midiInAddBuffer = absent.midiInAddBuffer;
pub const midiInPrepareHeader = absent.midiInPrepareHeader;
pub const midiInUnprepareHeader = absent.midiInUnprepareHeader;
pub const midiInGetDevCapsW = absent.midiInGetDevCapsW;
pub const midiInGetDevCapsA = absent.midiInGetDevCapsA;
pub const midiInGetID = absent.midiInGetID;
pub const midiInMessage = absent.midiInMessage;
pub const midiOutGetErrorTextA = absent.midiOutGetErrorTextA;
pub const midiOutGetErrorTextW = absent.midiOutGetErrorTextW;
pub const midiInGetErrorTextA = absent.midiInGetErrorTextA;
pub const midiInGetErrorTextW = absent.midiInGetErrorTextW;
pub const mixerGetID = absent.mixerGetID;
pub const mixerGetDevCapsW = absent.mixerGetDevCapsW;
pub const mixerGetLineInfoW = absent.mixerGetLineInfoW;
pub const mixerGetLineControlsW = absent.mixerGetLineControlsW;
pub const mixerGetControlDetailsW = absent.mixerGetControlDetailsW;
pub const mixerMessage = absent.mixerMessage;
pub const waveInMessage = absent.waveInMessage;
pub const mciGetErrorStringA = absent.mciGetErrorStringA;
pub const DefDriverProc = absent.DefDriverProc;

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
