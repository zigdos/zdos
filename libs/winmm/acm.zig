// AUDIO COMPRESSION MANAGER (MSACM32): a Windows without codecs.
// Compressed formats (MP3, ADPCM ...) are refused
// (ACMERR_NOTPOSSIBLE), and programs fall back. PCM converts to PCM:
// 8 or 16 bits, mono or stereo, any rate (nearest sample).
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const m = zdos.winmm_api;
const cc = w.cc;
const a = zdos.allocator;
const DWORD = w.DWORD;
const MMRESULT = u32;
const WAVEFORMATEX = m.WAVEFORMATEX;
const ACMSTREAMHEADER = m.ACMSTREAMHEADER;

const MMSYSERR_INVALHANDLE = 5;
const MMSYSERR_INVALFLAG = 10;
const MMSYSERR_INVALPARAM = 11;
const MMSYSERR_NOMEM = 7;
const ACMERR_NOTPOSSIBLE = 512;
const ACMERR_UNPREPARED = 514;

const WAVE_FORMAT_PCM = 1;
const ACM_FORMATSUGGESTF_WFORMATTAG = 0x00010000;
const ACM_FORMATSUGGESTF_NCHANNELS = 0x00020000;
const ACM_FORMATSUGGESTF_NSAMPLESPERSEC = 0x00040000;
const ACM_FORMATSUGGESTF_WBITSPERSAMPLE = 0x00080000;
const ACM_STREAMOPENF_QUERY = 0x00000001;
const ACM_STREAMSIZEF_DESTINATION = 0x00000001;
const STATUSF_DONE = 0x00010000;
const STATUSF_PREPARED = 0x00020000;

const Pcm = struct { channels: u16, rate: u32, bits: u16 };

fn pcmOf(f: *const WAVEFORMATEX) ?Pcm {
    if (f.wFormatTag != WAVE_FORMAT_PCM) return null;
    if (f.nChannels < 1 or f.nChannels > 2 or (f.wBitsPerSample != 8 and f.wBitsPerSample != 16) or f.nSamplesPerSec == 0) return null;
    return .{ .channels = f.nChannels, .rate = f.nSamplesPerSec, .bits = f.wBitsPerSample };
}

fn frameOf(p: Pcm) u32 {
    return @as(u32, p.channels) * (p.bits / 8);
}

fn setPcm(f: *WAVEFORMATEX, p: Pcm) void {
    f.wFormatTag = WAVE_FORMAT_PCM;
    f.nChannels = p.channels;
    f.nSamplesPerSec = p.rate;
    f.wBitsPerSample = p.bits;
    f.nBlockAlign = @intCast(frameOf(p));
    f.nAvgBytesPerSec = p.rate * frameOf(p);
}

// A PCM format for src, keeping what the flags fix in dst
pub fn acmFormatSuggest(_: usize, src: ?*const WAVEFORMATEX, dst: ?*WAVEFORMATEX, size: DWORD, flags: DWORD) callconv(cc) MMRESULT {
    const s = src orelse return MMSYSERR_INVALPARAM;
    const d = dst orelse return MMSYSERR_INVALPARAM;
    if (size < 16) return MMSYSERR_INVALPARAM;
    var p = pcmOf(s) orelse return ACMERR_NOTPOSSIBLE;
    if (flags & ACM_FORMATSUGGESTF_WFORMATTAG != 0 and d.wFormatTag != WAVE_FORMAT_PCM) return ACMERR_NOTPOSSIBLE;
    if (flags & ACM_FORMATSUGGESTF_NCHANNELS != 0) p.channels = d.nChannels;
    if (flags & ACM_FORMATSUGGESTF_NSAMPLESPERSEC != 0) p.rate = d.nSamplesPerSec;
    if (flags & ACM_FORMATSUGGESTF_WBITSPERSAMPLE != 0) p.bits = d.wBitsPerSample;
    if (p.channels < 1 or p.channels > 2 or (p.bits != 8 and p.bits != 16) or p.rate == 0) return ACMERR_NOTPOSSIBLE;
    setPcm(d, p);
    if (size >= @sizeOf(WAVEFORMATEX)) d.cbSize = 0;
    return 0;
}

const Stream = struct { tag: u32 = stream_tag, src: Pcm, dst: Pcm };
const stream_tag: u32 = 0x4D434153; // "SACM"

fn streamOf(h: usize) ?*Stream {
    if (h == 0) return null;
    const s: *Stream = @ptrFromInt(h);
    return if (s.tag == stream_tag) s else null;
}

pub fn acmStreamOpen(out: ?*usize, _: usize, src: ?*const WAVEFORMATEX, dst: ?*const WAVEFORMATEX, filter: ?*const anyopaque, _: usize, _: usize, flags: DWORD) callconv(cc) MMRESULT {
    const sp = pcmOf(src orelse return MMSYSERR_INVALPARAM) orelse return ACMERR_NOTPOSSIBLE;
    const dp = pcmOf(dst orelse return MMSYSERR_INVALPARAM) orelse return ACMERR_NOTPOSSIBLE;
    if (filter != null) return ACMERR_NOTPOSSIBLE;
    if (flags & ACM_STREAMOPENF_QUERY != 0) return 0;
    const o = out orelse return MMSYSERR_INVALPARAM;
    const s = a.create(Stream) catch return MMSYSERR_NOMEM;
    s.* = .{ .src = sp, .dst = dp };
    o.* = @intFromPtr(s);
    return 0;
}

pub fn acmStreamClose(h: usize, _: DWORD) callconv(cc) MMRESULT {
    const s = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    s.tag = 0;
    a.destroy(s);
    return 0;
}

// Nothing is queued: conversions finish within acmStreamConvert
pub fn acmStreamReset(h: usize, _: DWORD) callconv(cc) MMRESULT {
    _ = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    return 0;
}

// Frames in out for n frames in, and back
fn framesOut(s: *const Stream, n: u64) u64 {
    return n * s.dst.rate / s.src.rate;
}

fn framesIn(s: *const Stream, n: u64) u64 {
    return (n * s.src.rate + s.dst.rate - 1) / s.dst.rate;
}

pub fn acmStreamSize(h: usize, n: DWORD, out: ?*DWORD, flags: DWORD) callconv(cc) MMRESULT {
    const s = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    const o = out orelse return MMSYSERR_INVALPARAM;
    const bytes: u64 = if (flags & ACM_STREAMSIZEF_DESTINATION != 0)
        framesIn(s, n / frameOf(s.dst)) * frameOf(s.src)
    else
        framesOut(s, n / frameOf(s.src)) * frameOf(s.dst);
    if (bytes == 0 and n > 0) return ACMERR_NOTPOSSIBLE;
    o.* = @intCast(@min(bytes, std.math.maxInt(DWORD)));
    return 0;
}

pub fn acmStreamPrepareHeader(h: usize, hdr: ?*ACMSTREAMHEADER, _: DWORD) callconv(cc) MMRESULT {
    _ = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    const x = hdr orelse return MMSYSERR_INVALPARAM;
    x.fdwStatus |= STATUSF_PREPARED;
    return 0;
}

pub fn acmStreamUnprepareHeader(h: usize, hdr: ?*ACMSTREAMHEADER, _: DWORD) callconv(cc) MMRESULT {
    _ = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    const x = hdr orelse return MMSYSERR_INVALPARAM;
    if (x.fdwStatus & STATUSF_PREPARED == 0) return ACMERR_UNPREPARED;
    x.fdwStatus &= ~@as(DWORD, STATUSF_PREPARED);
    return 0;
}

// A sample as 16 bits (channel c of frame f)
fn sample(p: Pcm, buf: [*]const u8, f: u64, c: u16) i32 {
    const ch: u64 = if (c < p.channels) c else 0;
    const i: usize = @intCast(f * p.channels + ch);
    if (p.bits == 8) return (@as(i32, buf[i]) - 128) << 8;
    const at = i * 2;
    return std.mem.readInt(i16, buf[at..][0..2], .little);
}

pub fn acmStreamConvert(h: usize, hdr: ?*ACMSTREAMHEADER, _: DWORD) callconv(cc) MMRESULT {
    const s = streamOf(h) orelse return MMSYSERR_INVALHANDLE;
    const x = hdr orelse return MMSYSERR_INVALPARAM;
    if (x.fdwStatus & STATUSF_PREPARED == 0) return ACMERR_UNPREPARED;
    const src = x.pbSrc orelse return MMSYSERR_INVALPARAM;
    const dst = x.pbDst orelse return MMSYSERR_INVALPARAM;
    const in_frames: u64 = x.cbSrcLength / frameOf(s.src);
    const out_frames: u64 = @min(framesOut(s, in_frames), x.cbDstLength / frameOf(s.dst));
    var f: u64 = 0;
    while (f < out_frames) : (f += 1) {
        const from = @min(f * s.src.rate / s.dst.rate, in_frames - 1);
        var c: u16 = 0;
        while (c < s.dst.channels) : (c += 1) {
            // stereo to mono: both channels' mean:
            var v = sample(s.src, src, from, c);
            if (s.src.channels == 2 and s.dst.channels == 1) v = @divTrunc(v + sample(s.src, src, from, 1), 2);
            const i: usize = @intCast(f * s.dst.channels + c);
            if (s.dst.bits == 8) {
                dst[i] = @intCast((v >> 8) + 128);
            } else {
                const at = i * 2;
                std.mem.writeInt(i16, dst[at..][0..2], @intCast(v), .little);
            }
        }
    }
    x.cbSrcLengthUsed = @intCast(@min(framesIn(s, out_frames), in_frames) * frameOf(s.src));
    x.cbDstLengthUsed = @intCast(out_frames * frameOf(s.dst));
    x.fdwStatus |= STATUSF_DONE;
    return 0;
}

// ACM 3.50, as Windows 2000 and later
pub fn acmGetVersion() callconv(cc) DWORD {
    return 0x03320000;
}

// The drivers and formats it counts: none (PCM is built in)
pub fn acmMetrics(_: usize, metric: u32, out: ?*anyopaque) callconv(cc) MMRESULT {
    const o: *align(1) DWORD = @ptrCast(out orelse return MMSYSERR_INVALPARAM);
    // ACM_METRIC_COUNT_DRIVERS ... _COUNT_LOCAL_DISABLED (1-9),
    // ACM_METRIC_MAX_SIZE_FORMAT (50), _FILTER (51):
    o.* = switch (metric) {
        1...9 => 0,
        50 => @sizeOf(WAVEFORMATEX),
        51 => 0,
        else => return MMSYSERR_INVALPARAM,
    };
    return 0;
}

// No codec drivers to list
pub fn acmDriverEnum(f: ?*const anyopaque, _: usize, flags: DWORD) callconv(cc) MMRESULT {
    _ = f orelse return MMSYSERR_INVALPARAM;
    if (flags & ~@as(DWORD, 0xC0000000) != 0) return MMSYSERR_INVALFLAG;
    return 0;
}

// FORMATS AND DRIVERS: the one format tag (PCM) and its standard
// formats (8000 to 48000 Hz, 8 or 16 bits, mono or stereo); the
// built-in PCM converter answers as a driver (opened, described),
// though acmDriverEnum and acmMetrics count none

const pcm_id: usize = 0x4D435043; // HACMDRIVERID ("CPCM")
const pcm_driver: usize = 0x4D435044; // HACMDRIVER
const SUPPORTF_CONVERTER = 0x00000002;
const ACM_FORMATTAGDETAILSF_INDEX = 0;
const ACM_FORMATTAGDETAILSF_FORMATTAG = 1;
const ACM_FORMATTAGDETAILSF_LARGESTSIZE = 2;
const ACM_FORMATDETAILSF_INDEX = 0;
const ACM_FORMATDETAILSF_FORMAT = 1;
const ACM_FORMATENUMF_WFORMATTAG = 0x00010000;
const ACM_FORMATENUMF_NCHANNELS = 0x00020000;
const ACM_FORMATENUMF_NSAMPLESPERSEC = 0x00040000;
const ACM_FORMATENUMF_WBITSPERSAMPLE = 0x00080000;
const ACM_FORMATENUMF_CONVERT = 0x00100000;
const ACM_FORMATENUMF_SUGGEST = 0x00200000;
const ACM_FORMATENUMF_HARDWARE = 0x00400000;

const rates = [_]u32{ 8000, 11025, 22050, 44100, 48000 };
const formats = rates.len * 4;

// Standard format i: rate, then 8 / 16 bits, then mono / stereo
fn standard(i: usize) Pcm {
    return .{ .rate = rates[i / 4], .bits = if (i / 2 % 2 == 0) 8 else 16, .channels = @intCast(i % 2 + 1) };
}

fn text(comptime T: type, out: []T, t: []const u8) void {
    const n = @min(t.len, out.len - 1);
    for (t[0..n], 0..) |c, k| out[k] = c;
    out[n] = 0;
    @memset(out[n + 1 ..], 0);
}

// "44,100 kHz, 16 Bit, Stereo"
fn describe(comptime T: type, out: []T, p: Pcm) void {
    var b: [64]u8 = undefined;
    const t = std.fmt.bufPrint(&b, "{d},{d:0>3} kHz, {d} Bit, {s}", .{ p.rate / 1000, p.rate % 1000, p.bits, if (p.channels == 2) "Stereo" else "Mono" }) catch "";
    text(T, out, t);
}

fn driverOk(had: usize) bool {
    return had == 0 or had == pcm_driver or had == pcm_id;
}

fn tagDetails(comptime T: type, had: usize, d: ?*m.ACMFORMATTAGDETAILS(T), flags: DWORD) MMRESULT {
    const x = d orelse return MMSYSERR_INVALPARAM;
    if (!driverOk(had)) return MMSYSERR_INVALHANDLE;
    switch (flags & 0xF) {
        ACM_FORMATTAGDETAILSF_INDEX => if (x.dwFormatTagIndex != 0) return ACMERR_NOTPOSSIBLE,
        ACM_FORMATTAGDETAILSF_FORMATTAG => if (x.dwFormatTag != WAVE_FORMAT_PCM) return ACMERR_NOTPOSSIBLE,
        ACM_FORMATTAGDETAILSF_LARGESTSIZE => if (x.dwFormatTag != 0 and x.dwFormatTag != WAVE_FORMAT_PCM) return ACMERR_NOTPOSSIBLE,
        else => return MMSYSERR_INVALFLAG,
    }
    x.dwFormatTagIndex = 0;
    x.dwFormatTag = WAVE_FORMAT_PCM;
    x.cbFormatSize = 16; // PCMWAVEFORMAT
    x.fdwSupport = SUPPORTF_CONVERTER;
    x.cStandardFormats = formats;
    text(T, &x.szFormatTag, "PCM");
    return 0;
}

pub fn acmFormatTagDetailsA(had: usize, d: ?*m.ACMFORMATTAGDETAILSA, flags: DWORD) callconv(cc) MMRESULT {
    return tagDetails(u8, had, d, flags);
}

pub fn acmFormatTagDetailsW(had: usize, d: ?*m.ACMFORMATTAGDETAILSW, flags: DWORD) callconv(cc) MMRESULT {
    return tagDetails(u16, had, d, flags);
}

// Format p into the caller's WAVEFORMATEX (cbwfx bytes of it)
fn put(comptime T: type, x: *m.ACMFORMATDETAILS(T), index: usize, p: Pcm) bool {
    const f = x.pwfx orelse return false;
    if (x.cbwfx < 16) return false;
    const cb = f.cbSize;
    setPcm(f, p);
    f.cbSize = if (x.cbwfx >= @sizeOf(WAVEFORMATEX)) 0 else cb;
    x.dwFormatIndex = @intCast(index);
    x.dwFormatTag = WAVE_FORMAT_PCM;
    x.fdwSupport = SUPPORTF_CONVERTER;
    describe(T, &x.szFormat, p);
    return true;
}

fn formatDetails(comptime T: type, had: usize, d: ?*m.ACMFORMATDETAILS(T), flags: DWORD) MMRESULT {
    const x = d orelse return MMSYSERR_INVALPARAM;
    if (!driverOk(had)) return MMSYSERR_INVALHANDLE;
    switch (flags & 0xF) {
        ACM_FORMATDETAILSF_INDEX => {
            if (x.dwFormatTag != WAVE_FORMAT_PCM or x.dwFormatIndex >= formats) return ACMERR_NOTPOSSIBLE;
            if (!put(T, x, x.dwFormatIndex, standard(x.dwFormatIndex))) return MMSYSERR_INVALPARAM;
        },
        ACM_FORMATDETAILSF_FORMAT => {
            const p = pcmOf(x.pwfx orelse return MMSYSERR_INVALPARAM) orelse return ACMERR_NOTPOSSIBLE;
            x.dwFormatTag = WAVE_FORMAT_PCM;
            x.fdwSupport = SUPPORTF_CONVERTER;
            describe(T, &x.szFormat, p);
        },
        else => return MMSYSERR_INVALFLAG,
    }
    return 0;
}

pub fn acmFormatDetailsA(had: usize, d: ?*m.ACMFORMATDETAILSA, flags: DWORD) callconv(cc) MMRESULT {
    return formatDetails(u8, had, d, flags);
}

pub fn acmFormatDetailsW(had: usize, d: ?*m.ACMFORMATDETAILSW, flags: DWORD) callconv(cc) MMRESULT {
    return formatDetails(u16, had, d, flags);
}

fn FormatCb(comptime T: type) type {
    return *const fn (usize, *m.ACMFORMATDETAILS(T), usize, DWORD) callconv(cc) w.BOOL;
}

// The standard formats the flags let through (pwfx's fields to
// match), each to the callback until it returns FALSE
fn formatEnum(comptime T: type, had: usize, d: ?*m.ACMFORMATDETAILS(T), cb: ?*const anyopaque, inst: usize, flags: DWORD) MMRESULT {
    const x = d orelse return MMSYSERR_INVALPARAM;
    const f: FormatCb(T) = @ptrCast(@alignCast(cb orelse return MMSYSERR_INVALPARAM));
    const want = x.pwfx orelse return MMSYSERR_INVALPARAM;
    if (!driverOk(had)) return MMSYSERR_INVALHANDLE;
    if (flags & ACM_FORMATENUMF_HARDWARE != 0) return 0;
    if (flags & ACM_FORMATENUMF_WFORMATTAG != 0 and want.wFormatTag != WAVE_FORMAT_PCM) return 0;
    // convertible from want: from PCM only:
    if (flags & (ACM_FORMATENUMF_CONVERT | ACM_FORMATENUMF_SUGGEST) != 0 and pcmOf(want) == null) return 0;
    const ref = want.*;
    for (0..formats) |i| {
        const p = standard(i);
        if (flags & ACM_FORMATENUMF_NCHANNELS != 0 and p.channels != ref.nChannels) continue;
        if (flags & ACM_FORMATENUMF_NSAMPLESPERSEC != 0 and p.rate != ref.nSamplesPerSec) continue;
        if (flags & ACM_FORMATENUMF_WBITSPERSAMPLE != 0 and p.bits != ref.wBitsPerSample) continue;
        if (!put(T, x, i, p)) return MMSYSERR_INVALPARAM;
        if (f(pcm_id, x, inst, SUPPORTF_CONVERTER) == 0) break;
    }
    return 0;
}

pub fn acmFormatEnumA(had: usize, d: ?*m.ACMFORMATDETAILSA, cb: ?*const anyopaque, inst: usize, flags: DWORD) callconv(cc) MMRESULT {
    return formatEnum(u8, had, d, cb, inst, flags);
}

pub fn acmFormatEnumW(had: usize, d: ?*m.ACMFORMATDETAILSW, cb: ?*const anyopaque, inst: usize, flags: DWORD) callconv(cc) MMRESULT {
    return formatEnum(u16, had, d, cb, inst, flags);
}

fn tagEnum(comptime T: type, had: usize, d: ?*m.ACMFORMATTAGDETAILS(T), cb: ?*const anyopaque, inst: usize) MMRESULT {
    const x = d orelse return MMSYSERR_INVALPARAM;
    const f: *const fn (usize, *m.ACMFORMATTAGDETAILS(T), usize, DWORD) callconv(cc) w.BOOL = @ptrCast(@alignCast(cb orelse return MMSYSERR_INVALPARAM));
    x.dwFormatTag = WAVE_FORMAT_PCM;
    const r = tagDetails(T, had, x, ACM_FORMATTAGDETAILSF_FORMATTAG);
    if (r != 0) return r;
    _ = f(pcm_id, x, inst, SUPPORTF_CONVERTER);
    return 0;
}

pub fn acmFormatTagEnumA(had: usize, d: ?*m.ACMFORMATTAGDETAILSA, cb: ?*const anyopaque, inst: usize, _: DWORD) callconv(cc) MMRESULT {
    return tagEnum(u8, had, d, cb, inst);
}

pub fn acmFormatTagEnumW(had: usize, d: ?*m.ACMFORMATTAGDETAILSW, cb: ?*const anyopaque, inst: usize, _: DWORD) callconv(cc) MMRESULT {
    return tagEnum(u16, had, d, cb, inst);
}

// No filters (volume, echo ...)
pub fn acmFilterEnumA(_: usize, d: ?*anyopaque, cb: ?*const anyopaque, _: usize, _: DWORD) callconv(cc) MMRESULT {
    if (d == null or cb == null) return MMSYSERR_INVALPARAM;
    return 0;
}

pub fn acmFilterEnumW(had: usize, d: ?*anyopaque, cb: ?*const anyopaque, inst: usize, flags: DWORD) callconv(cc) MMRESULT {
    return acmFilterEnumA(had, d, cb, inst, flags);
}

pub fn acmDriverOpen(out: ?*usize, id: usize, _: DWORD) callconv(cc) MMRESULT {
    const o = out orelse return MMSYSERR_INVALPARAM;
    if (id != pcm_id) return MMSYSERR_INVALHANDLE;
    o.* = pcm_driver;
    return 0;
}

pub fn acmDriverClose(had: usize, _: DWORD) callconv(cc) MMRESULT {
    return if (had == pcm_driver) 0 else MMSYSERR_INVALHANDLE;
}

// The driver of a stream or driver handle: the PCM converter
pub fn acmDriverID(obj: usize, out: ?*usize, _: DWORD) callconv(cc) MMRESULT {
    const o = out orelse return MMSYSERR_INVALPARAM;
    if (obj != pcm_driver and obj != pcm_id and streamOf(obj) == null) return MMSYSERR_INVALHANDLE;
    o.* = pcm_id;
    return 0;
}

// Up to cbStruct bytes of it
fn driverDetails(comptime T: type, id: usize, d: ?*m.ACMDRIVERDETAILS(T)) MMRESULT {
    const x = d orelse return MMSYSERR_INVALPARAM;
    if (id != pcm_id and id != pcm_driver) return MMSYSERR_INVALHANDLE;
    var full = std.mem.zeroes(m.ACMDRIVERDETAILS(T));
    full.fccType = std.mem.readInt(u32, "audc", .little);
    full.wMid = 1; // MM_MICROSOFT
    full.wPid = 38;
    full.vdwACM = 0x03320000;
    full.vdwDriver = 0x05000000;
    full.fdwSupport = SUPPORTF_CONVERTER;
    full.cFormatTags = 1;
    text(T, &full.szShortName, "MS-PCM");
    text(T, &full.szLongName, "Microsoft PCM Converter");
    const n = @min(x.cbStruct, @sizeOf(m.ACMDRIVERDETAILS(T)));
    if (n < 4) return MMSYSERR_INVALPARAM;
    full.cbStruct = n;
    @memcpy(std.mem.asBytes(x)[0..n], std.mem.asBytes(&full)[0..n]);
    return 0;
}

pub fn acmDriverDetailsA(id: usize, d: ?*m.ACMDRIVERDETAILSA, _: DWORD) callconv(cc) MMRESULT {
    return driverDetails(u8, id, d);
}

pub fn acmDriverDetailsW(id: usize, d: ?*m.ACMDRIVERDETAILSW, _: DWORD) callconv(cc) MMRESULT {
    return driverDetails(u16, id, d);
}
