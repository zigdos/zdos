// SOUND IN (waveIn): a device per card input, WAVE_MAPPER the one set.
// A thread fills the buffers in order.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../winmm.zig");
const w = zdos.win32;
const m = zdos.winmm_api;
const sound = zdos.sound;
const cc = w.cc;
const a = zdos.allocator;
const UINT = w.UINT;
const HANDLE = w.HANDLE;
const MMRESULT = u32;
const WAVEHDR = m.WAVEHDR;
const K = core.K;

const MMSYSERR_NOERROR = 0;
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
const WAVE_FORMAT_QUERY = 0x1;
const WAVE_MAPPER: UINT = 0xFFFFFFFF;
const WIM_OPEN = 0x3BE;
const WIM_CLOSE = 0x3BF;
const WIM_DATA = 0x3C0;
const WHDR_DONE = 0x1;
const WHDR_PREPARED = 0x2;
const WHDR_INQUEUE = 0x10;

const magic = 0x57494E20; // "WIN "

const Recorder = struct {
    magic: u32 = magic,
    format: core.Format,
    input: sound.Input,
    to: core.Listener,
    queue: std.ArrayListUnmanaged(*WAVEHDR) = .empty,
    busy: std.atomic.Value(u32) = .init(0),
    thread: HANDLE = 0,
    closing: std.atomic.Value(bool) = .init(false),
    started: bool = false, // with busy taken

    fn take(r: *Recorder) void {
        while (r.busy.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) K().Sleep(0);
    }

    fn give(r: *Recorder) void {
        r.busy.store(0, .release);
    }

    // busy taken: the first buffer leaves the queue
    fn finish(r: *Recorder) *WAVEHDR {
        const h = r.queue.orderedRemove(0);
        h.dwFlags = (h.dwFlags | WHDR_DONE) & ~@as(u32, WHDR_INQUEUE);
        return h;
    }
};

fn recorderOf(h: HANDLE) ?*Recorder {
    if (h == 0 or h % @alignOf(Recorder) != 0) return null;
    const r: *Recorder = @ptrFromInt(h);
    return if (r.magic == magic) r else null;
}

fn recorder(p: ?*anyopaque) callconv(cc) u32 {
    const r: *Recorder = @ptrCast(@alignCast(p.?));
    while (!r.closing.load(.acquire)) {
        r.take();
        const more = fill(r);
        const h = if (r.queue.items.len > 0 and r.queue.items[0].dwBytesRecorded >= whole(r, r.queue.items[0])) r.finish() else null;
        r.give();
        if (h) |x| r.to.tell(@intFromPtr(r), WIM_DATA, @intFromPtr(x));
        if (!more and h == null) K().Sleep(5);
    }
    return 0;
}

// The whole frames a buffer holds, in bytes
fn whole(r: *const Recorder, h: *const WAVEHDR) u32 {
    return h.dwBufferLength - h.dwBufferLength % (r.format.channels * (r.format.bits / 8));
}

// busy taken: what is recorded into the first buffer, or dropped
// while stopped or without one. False: nothing waits.
fn fill(r: *Recorder) bool {
    var got: [4096]u8 align(2) = undefined;
    const in_size = r.format.outBits() / 8;
    const out_size = r.format.bits / 8;
    var most: usize = got.len;
    var to: ?[]u8 = null;
    if (r.started and r.queue.items.len > 0) {
        const h = r.queue.items[0];
        const data = h.lpData orelse return false;
        to = data[h.dwBytesRecorded..whole(r, h)];
        most = @min(most, to.?.len / out_size * in_size);
        if (most == 0) return false;
    }
    if ((r.input.available() catch 0) < in_size * r.format.channels) return false;
    const n = r.input.read(got[0..most]) catch return false;
    const out = to orelse return n > 0;
    if (in_size == out_size) {
        @memcpy(out[0..n], got[0..n]);
    } else for (std.mem.bytesAsSlice(i16, got[0..n]), 0..) |s, i| {
        const at = out[i * out_size ..];
        if (r.format.float) {
            std.mem.writeInt(u32, at[0..4], @bitCast(@as(f32, @floatFromInt(s)) / 32768), .little);
        } else if (out_size == 3) {
            std.mem.writeInt(i24, at[0..3], @as(i24, s) << 8, .little);
        } else std.mem.writeInt(i32, at[0..4], @as(i32, s) << 16, .little);
    }
    r.queue.items[0].dwBytesRecorded += @intCast(n / in_size * out_size);
    return n > 0;
}

pub fn waveInGetNumDevs() callconv(cc) UINT {
    var n: u32 = 0;
    while (sound.inputInfo(n) != null) n += 1;
    return n;
}

fn caps(comptime Char: type, id: usize, out: ?*anyopaque, size: UINT) MMRESULT {
    const Caps = extern struct { wMid: u16, wPid: u16, vDriverVersion: u32, szPname: [32]Char, dwFormats: u32, wChannels: u16, wReserved1: u16 };
    const index: u32 = if (@as(u32, @truncate(id)) == WAVE_MAPPER) 0 else @truncate(id);
    const in = sound.inputInfo(index) orelse return MMSYSERR_BADDEVICEID;
    const o = out orelse return MMSYSERR_INVALPARAM;
    if (size < @sizeOf(Caps)) return MMSYSERR_INVALPARAM;
    var c = std.mem.zeroes(Caps);
    c.wMid = 0xFFFF;
    c.vDriverVersion = 0x0100;
    const name = sound.kindName(in.kind);
    for (name[0..@min(name.len, 31)], 0..) |ch, i| c.szPname[i] = ch;
    c.dwFormats = 0xFFF; // 11, 22, 44 kHz; 8, 16 bits; mono, stereo
    c.wChannels = 2;
    @memcpy(@as([*]u8, @ptrCast(o))[0..@sizeOf(Caps)], std.mem.asBytes(&c));
    return MMSYSERR_NOERROR;
}

pub fn waveInGetDevCapsW(id: usize, out: ?*anyopaque, size: UINT) callconv(cc) MMRESULT {
    return caps(u16, id, out, size);
}

pub fn waveInGetDevCapsA(id: usize, out: ?*anyopaque, size: UINT) callconv(cc) MMRESULT {
    return caps(u8, id, out, size);
}

pub fn waveInOpen(out: ?*HANDLE, id: UINT, wf: ?*const anyopaque, callback: usize, instance: usize, flags: u32) callconv(cc) MMRESULT {
    if (waveInGetNumDevs() == 0) return MMSYSERR_NODRIVER;
    const info = if (id == WAVE_MAPPER) null else sound.inputInfo(id) orelse return MMSYSERR_BADDEVICEID;
    const given: *align(1) const m.WAVEFORMATEX = @ptrCast(wf orelse return MMSYSERR_INVALPARAM);
    const format = core.formatOf(given) orelse return WAVERR_BADFORMAT;
    if (format.rate < 8000) return WAVERR_BADFORMAT;
    if (flags & WAVE_FORMAT_QUERY != 0) return MMSYSERR_NOERROR;
    const o = out orelse return MMSYSERR_INVALPARAM;
    const input = sound.openInput(if (info) |*i| i.id[0..i.id_len] else null, format.rate, format.channels, format.outBits()) catch |err| return switch (err) {
        error.AccessDenied => MMSYSERR_ALLOCATED,
        error.OutOfMemory => MMSYSERR_NOMEM,
        else => MMSYSERR_NODRIVER,
    };
    const r = a.create(Recorder) catch {
        input.close();
        return MMSYSERR_NOMEM;
    };
    r.* = .{ .format = format, .input = input, .to = .{ .callback = callback, .instance = instance, .kind = flags } };
    r.thread = K().CreateThread(null, 0, recorder, r, 0, null);
    if (r.thread == 0) {
        input.close();
        a.destroy(r);
        return MMSYSERR_NOMEM;
    }
    o.* = @intFromPtr(r);
    r.to.tell(o.*, WIM_OPEN, 0);
    return MMSYSERR_NOERROR;
}

pub fn waveInClose(h: HANDLE) callconv(cc) MMRESULT {
    const r = recorderOf(h) orelse return MMSYSERR_INVALHANDLE;
    r.take();
    const left = r.queue.items.len;
    r.give();
    if (left > 0) return WAVERR_STILLPLAYING;
    r.closing.store(true, .release);
    _ = K().WaitForSingleObject(r.thread, 5000);
    _ = K().CloseHandle(r.thread);
    r.input.close();
    r.to.tell(h, WIM_CLOSE, 0);
    r.magic = 0;
    r.queue.deinit(a);
    a.destroy(r);
    return MMSYSERR_NOERROR;
}

pub fn waveInPrepareHeader(h: HANDLE, hdr: ?*WAVEHDR, _: UINT) callconv(cc) MMRESULT {
    _ = recorderOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = hdr orelse return MMSYSERR_INVALPARAM;
    p.dwFlags = (p.dwFlags | WHDR_PREPARED) & ~@as(u32, WHDR_DONE);
    return MMSYSERR_NOERROR;
}

pub fn waveInUnprepareHeader(h: HANDLE, hdr: ?*WAVEHDR, _: UINT) callconv(cc) MMRESULT {
    _ = recorderOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = hdr orelse return MMSYSERR_INVALPARAM;
    if (p.dwFlags & WHDR_INQUEUE != 0) return WAVERR_STILLPLAYING;
    p.dwFlags &= ~@as(u32, WHDR_PREPARED);
    return MMSYSERR_NOERROR;
}

pub fn waveInAddBuffer(h: HANDLE, hdr: ?*WAVEHDR, _: UINT) callconv(cc) MMRESULT {
    const r = recorderOf(h) orelse return MMSYSERR_INVALHANDLE;
    const p = hdr orelse return MMSYSERR_INVALPARAM;
    if (p.dwFlags & WHDR_PREPARED == 0) return WAVERR_UNPREPARED;
    if (p.dwFlags & WHDR_INQUEUE != 0) return WAVERR_STILLPLAYING;
    r.take();
    defer r.give();
    r.queue.append(a, p) catch return MMSYSERR_NOMEM;
    p.dwBytesRecorded = 0;
    p.dwFlags = (p.dwFlags | WHDR_INQUEUE) & ~@as(u32, WHDR_DONE);
    return MMSYSERR_NOERROR;
}

pub fn waveInStart(h: HANDLE) callconv(cc) MMRESULT {
    const r = recorderOf(h) orelse return MMSYSERR_INVALHANDLE;
    r.take();
    defer r.give();
    // Earlier sound is dropped:
    while (!r.started and fill(r)) {}
    r.started = true;
    return MMSYSERR_NOERROR;
}

// A buffer begun is done as it is, the others stay
pub fn waveInStop(h: HANDLE) callconv(cc) MMRESULT {
    const r = recorderOf(h) orelse return MMSYSERR_INVALHANDLE;
    r.take();
    r.started = false;
    const begun = r.queue.items.len > 0 and r.queue.items[0].dwBytesRecorded > 0;
    const hdr = if (begun) r.finish() else null;
    r.give();
    if (hdr) |x| r.to.tell(h, WIM_DATA, @intFromPtr(x));
    return MMSYSERR_NOERROR;
}

pub fn waveInReset(h: HANDLE) callconv(cc) MMRESULT {
    const r = recorderOf(h) orelse return MMSYSERR_INVALHANDLE;
    r.take();
    r.started = false;
    r.give();
    while (true) {
        r.take();
        const hdr = if (r.queue.items.len > 0) r.finish() else null;
        r.give();
        r.to.tell(h, WIM_DATA, @intFromPtr(hdr orelse return MMSYSERR_NOERROR));
    }
}

// No driver messages
pub fn waveInMessage(_: HANDLE, _: UINT, _: usize, _: usize) callconv(cc) MMRESULT {
    return MMSYSERR_NOTSUPPORTED;
}
