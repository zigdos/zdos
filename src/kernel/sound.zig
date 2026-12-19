// Sound card samples: each open is a stream, resampled where
// its rate isn't the card rate (SOUNDRATE=); the task SOUND
// mixes them every 5 ms (10 for one), as do sound calls.
//
// ANOTHER CARD (a USB device came or went, SNDOUTPUT=)
// Writers wait while the old card plays what it has; then the
// new one starts and each writer follows its rate. What a card
// pulled out still held is lost.
//
// LOCKS
// Kernel lock: the stream table. A writer converts without it,
// its stream marked writing. Sound lock: the card and the mix
// (a ring has one writer and one reader). Kernel lock first.
const std = @import("std");
const abi = @import("abi.zig");
const drv = @import("drv.zig");
const drivers = @import("drivers.zig");
const perm = @import("perm.zig");
const tasks = @import("tasks.zig");
const platform = @import("../platform.zig");
const record = @import("record.zig");

pub const Error = error{ NotSupported, InvalidArgument, AccessDenied, InvalidHandle, OutOfMemory };

pub const Frame = [2]i16;

const max_streams = 16;
const ring_ms = 340; // a stream ring holds this much
pub const window_frames = 2048; // a resampler input window
const period_ns = 5_000_000; // with one stream twice that
const lead_ms = 340; // the card ahead at most
const lead_bytes = 60 * 1024; // within its 64 KiB buffer
const floor_start_ms = 20; // and at least this far
const floor_max_ms = 40; // 5 ms more at each run-dry
const mix_frames = 1024;

// THE CARD (SOUND LOCK)

var card_on = false;
var card_now: *const drv.SoundCard = undefined; // while card_on
var refused: u32 = 0; // bits: those that didn't start (cardBit)
// Read by writers too, without the lock:
var out_rate = std.atomic.Value(u32).init(0);
var leaving = std.atomic.Value(bool).init(false); // the card plays out
var leave_until: u64 = 0;
var first_rate: u32 = 0; // the first program's
var wanted: u32 = 0; // the rate asked of the card
var rate_fixed: u32 = 0; // SOUNDRATE= (0: first)
var rate_min: u32 = 0;
var mixing = true; // MIXER=
var volume: u32 = 80;
// Card positions in frames: written (head) and heard
var head: u64 = 0;
var heard: u64 = 0;
var floor_ms: u32 = floor_start_ms;
var flowing = false; // the last mix had samples
var live_count: u32 = 0;
var acc: [mix_frames][2]i32 = undefined;
var out: [mix_frames]Frame = undefined;

var task_started = false;
// Counts opens: the task waits on it while the card is off
var starts = std.atomic.Value(u32).init(0);
var start_waiters: tasks.WaitQueue = .{};

// THE STREAMS (KERNEL LOCK)

pub const Resampler = struct {
    on: bool = false,
    window: [*]Frame = undefined,
    count: usize = 0, // frames in the window
    pos: usize = 0, // the next output: whole frames
    frac: u32 = 0, // and the fraction, of 2^32
    step_int: u32 = 0,
    step_frac: u32 = 0,
    reach: usize = 0, // taps each side of pos
    scale: u64 = 0, // table entries per frame, 16.16
    gain: i64 = 0, // the cutoff, 16.16

    pub fn advance(r: *Resampler) void {
        const f, const carry = @addWithOverflow(r.frac, r.step_frac);
        r.frac = f;
        r.pos += r.step_int + carry;
    }
};

const Stream = struct {
    used: bool = false,
    gen: u32 = 0,
    program: ?*const anyopaque = null, // api.Program
    in_rate: u32 = 0,
    channels: u32 = 0,
    bits: u32 = 0,
    partial: [4]u8 = undefined, // a frame split across writes
    partial_len: usize = 0,
    pages: ?[*]align(4096) u8 = null, // ring, then window
    page_count: usize = 0,
    ring: [*]Frame = undefined,
    cap: usize = 0, // a power of two
    rate: std.atomic.Value(u32) = .init(0), // in the ring
    // Frame counts, wrapping (no 64-bit atomics on 32-bit x86):
    rd: std.atomic.Value(usize) = .init(0), // the mix
    wr: std.atomic.Value(usize) = .init(0), // the writer
    // Sound lock: in the mix, and the card position after its
    // last frame there; took: frames of the current block;
    // in_step: its frames reached the end of the last block
    live: bool = false,
    end: u64 = 0,
    took: usize = 0,
    in_step: bool = false,
    // Kernel lock: a write (or drain) works on it unlocked
    writing: bool = false,
    // 0-100 (kernel lock); gains 16.16, asked and applied
    // (sound lock: applied follows in 10 ms)
    volume: u32 = 100,
    gain: i32 = 1 << 16,
    applied: i32 = 1 << 16,
    rs: Resampler = .{},
};

var streams = [_]Stream{.{}} ** max_streams;

// Any card there is: else nothing plays
fn haveCard() Error!void {
    if (drivers.sound_card != null) return;
    for (drivers.usb_outputs) |c| if (c != null) return;
    return error.NotSupported;
}

// Handles: the generation above the slot number
fn mine(program: *const anyopaque, handle: i32) Error!*Stream {
    if (handle <= 0) return error.InvalidHandle;
    const h: u32 = @intCast(handle);
    const slot = (h & 0xFF) -% 1;
    if (slot >= max_streams) return error.InvalidHandle;
    const s = &streams[slot];
    if (!s.used or s.program != program or s.gen & 0x7F_FFFF != h >> 8) return error.InvalidHandle;
    return s;
}

pub fn open(program: *const anyopaque, rate: u32, channels: u32, bits: u32) Error!i32 {
    try haveCard();
    if (rate < 8000 or rate > 192_000 or (channels != 1 and channels != 2) or (bits != 8 and bits != 16)) return error.InvalidArgument;
    if (!mixing) try alone(program);
    const slot = for (&streams, 0..) |*s, i| {
        if (!s.used) break i;
    } else return error.AccessDenied;
    const s = &streams[slot];
    {
        tasks.soundLock();
        defer tasks.soundUnlock();
        if (live_count == 0) {
            first_rate = rate;
            refused = 0;
            try startCard();
        }
        // The ring in whole pages (enough for another card), the
        // window after it:
        const to = out_rate.raw;
        const cap = std.math.ceilPowerOfTwoAssert(usize, @intCast(@as(u64, @max(to, 48_000)) * ring_ms / 1000));
        const ring_bytes = cap * 4;
        const count = (ring_bytes + window_frames * 4) / 4096;
        const pages = platform.memory.allocPages(count, false) orelse return error.OutOfMemory;
        const gen = s.gen +% 1;
        s.* = .{
            .used = true,
            .gen = gen,
            .program = program,
            .in_rate = rate,
            .channels = channels,
            .bits = bits,
            .pages = pages,
            .page_count = count,
            .ring = @ptrCast(@alignCast(pages)),
            .cap = cap,
            .rate = .init(to),
            .live = true,
            .end = head,
        };
        s.rs.window = @ptrCast(@alignCast(pages + ring_bytes));
        if (rate != to) setupResampler(&s.rs, rate, to, s.rs.window);
        live_count += 1;
    }
    wakeTask();
    return @intCast((s.gen & 0x7F_FFFF) << 8 | (slot + 1));
}

// A card plays or records from now on
pub fn wakeTask() void {
    if (!task_started) task_started = tasks.kernelTask(&mixMain, 0, "SOUND", 20) != null;
    _ = starts.fetchAdd(1, .acq_rel);
    tasks.wake(&start_waiters);
}

// MIXER=false: others refused, own stream replaced
fn alone(program: *const anyopaque) Error!void {
    for (&streams) |*s| {
        if (!s.used) continue;
        if (s.program != program or s.writing) return error.AccessDenied;
        release(s);
    }
}

// Bit 0 the sound card, then the USB outputs
fn cardBit(c: *const drv.SoundCard) u32 {
    for (drivers.usb_outputs, 1..) |u, i| {
        if (u == c) return @as(u32, 1) << @intCast(i);
    }
    return 1;
}

// The card to play on (SNDOUTPUT=): a USB one set that isn't
// there gives way to the sound card, and the other way round
fn wantedCard() ?*const drv.SoundCard {
    var usb: ?*const drv.SoundCard = null;
    var number: u32 = 0;
    for (drivers.usb_outputs) |entry| {
        const c = entry orelse continue;
        number += 1;
        if (refused & cardBit(c) != 0) continue;
        if (usb == null or number == output_usb) usb = c;
    }
    const to_usb = output_usb != 0 and (output_usb <= number or output_usb == any_usb);
    const plain = if (refused & 1 == 0) drivers.sound_card else null;
    return if (to_usb) usb orelse plain else plain orelse usb;
}

// Sound lock held: the card wanted started, the one on stopped
fn startCard() Error!void {
    const want = if (rate_fixed != 0) rate_fixed else @max(first_rate, rate_min);
    leaving.store(false, .release);
    while (wantedCard()) |c| {
        if (card_on and card_now == c and wanted == want) return;
        if (card_on) card_now.stop(card_now.ctx);
        card_on = false;
        wanted = want;
        const rate = for ([_]u32{ want, 48_000, 44_100, 96_000, 32_000, 16_000 }) |r| {
            if (c.start(c.ctx, r)) break r;
        } else {
            refused |= cardBit(c);
            continue;
        };
        c.set_volume(c.ctx, volume);
        card_now = c;
        card_on = true;
        out_rate.store(rate, .release);
        head = 0;
        heard = 0;
        floor_ms = floor_start_ms;
        flowing = false;
        for (&streams) |*s| {
            s.end = 0;
            s.in_step = false;
        }
        return;
    }
    return error.NotSupported;
}

// A USB output plugged in (or null: pulled out, at once off)
pub fn usbOutput(i: usize, c: ?*const drv.SoundCard) void {
    {
        tasks.soundLock();
        defer tasks.soundUnlock();
        if (c == null and card_on and card_now == drivers.usb_outputs[i]) {
            card_now.stop(card_now.ctx);
            card_on = false;
        }
        drivers.usb_outputs[i] = c;
        refused = 0;
        if (live_count == 0) return;
    }
    wakeTask();
}

// Out of the mix, memory freed; the last stops the card
fn release(s: *Stream) void {
    tasks.soundLock();
    if (s.live) {
        s.live = false;
        live_count -= 1;
        if (live_count == 0 and card_on) {
            card_now.stop(card_now.ctx);
            card_on = false;
        }
    }
    tasks.soundUnlock();
    if (s.pages) |p| platform.memory.freePages(p, s.page_count);
    s.pages = null;
    s.program = null;
    s.used = false;
}

// THE WRITERS

// The samples, converted, into the stream, waiting while its
// ring is full: the bytes taken (fewer if a signal ends the
// wait)
pub fn write(program: *const anyopaque, handle: i32, data: []const u8) Error!usize {
    _ = try mine(program, handle);
    const s = untilIdle(program, handle) orelse return 0;
    s.writing = true;
    const held = tasks.dropKernel();
    const done = fill(s, data);
    if (held) _ = tasks.enterKernel();
    s.writing = false;
    return done;
}

// The stream once no other thread writes to it; null if it
// was closed meanwhile, or a signal ended the wait
fn untilIdle(program: *const anyopaque, handle: i32) ?*Stream {
    while (true) {
        const s = mine(program, handle) catch return null;
        if (!s.writing) return s;
        if (!pause(1)) return null;
    }
}

// The work of write, without the kernel lock
fn fill(s: *Stream, data: []const u8) usize {
    var block: [256]Frame = undefined;
    var done: usize = 0;
    while (true) {
        if (!atCardRate(s)) {
            pump();
            if (!tasks.sleep(2)) break;
            continue;
        }
        if (s.rs.on) resample(s);
        if (done == data.len) break;
        var room: usize = 0;
        if (s.rs.on) {
            if (window_frames - s.rs.count < block.len) compact(&s.rs);
            room = window_frames - s.rs.count;
        } else room = s.cap - (s.wr.raw -% s.rd.load(.acquire));
        if (room == 0) {
            pump();
            if (!tasks.sleep(2)) break;
            continue;
        }
        if (s.rs.on) {
            const r = decode(s, data[done..], s.rs.window[s.rs.count..][0..@min(room, block.len)]);
            s.rs.count += r.frames;
            done += r.used;
        } else {
            const r = decode(s, data[done..], block[0..@min(room, block.len)]);
            const wr = s.wr.raw;
            for (block[0..r.frames], 0..) |f, i| s.ring[(wr +% i) & (s.cap - 1)] = f;
            s.wr.store(wr +% r.frames, .release);
            done += r.used;
        }
    }
    pump();
    return done;
}

// The writer (or drain): false while the card changes. Once the
// mix is through with the ring, the resampler makes the new rate.
fn atCardRate(s: *Stream) bool {
    if (leaving.load(.acquire)) return false;
    const to = out_rate.load(.acquire);
    if (s.rate.raw == to) return true;
    if (s.wr.raw != s.rd.load(.acquire)) return false;
    // Frames not yet resampled stay, after zeros:
    const r = &s.rs;
    const reach = reachOf(s.in_rate, to);
    const from = r.pos;
    const left = if (r.on) @min(r.count -| from, window_frames - reach) else 0;
    if (left > 0) {
        const src = r.window[from..][0..left];
        const dst = r.window[reach..][0..left];
        if (from > reach) std.mem.copyForwards(Frame, dst, src) else std.mem.copyBackwards(Frame, dst, src);
    }
    setupResampler(r, s.in_rate, to, r.window);
    r.count += left;
    s.rate.store(to, .release);
    return true;
}

// A wait with the kernel lock given up: else the console, keys
// (Ctrl+C), and other threads of the program wait as long
pub fn pause(ms: u32) bool {
    const held = tasks.dropKernel();
    defer if (held) {
        _ = tasks.enterKernel();
    };
    return tasks.sleep(ms);
}

// Program bytes as frames into dst: a frame split across
// writes waits in partial. The bytes taken, the frames made.
fn decode(s: *Stream, data: []const u8, dst: []Frame) struct { used: usize, frames: usize } {
    const size = s.channels * s.bits / 8;
    var i: usize = 0;
    var n: usize = 0;
    while (n < dst.len) {
        const need = size - s.partial_len;
        if (data.len - i < need) {
            @memcpy(s.partial[s.partial_len..][0 .. data.len - i], data[i..]);
            s.partial_len += data.len - i;
            i = data.len;
            break;
        }
        var f: [4]u8 = undefined;
        @memcpy(f[0..s.partial_len], s.partial[0..s.partial_len]);
        @memcpy(f[s.partial_len..size], data[i..][0..need]);
        i += need;
        s.partial_len = 0;
        dst[n] = sample(s, &f);
        n += 1;
    }
    return .{ .used = i, .frames = n };
}

// A frame as 16-bit stereo (8-bit is unsigned)
fn sample(s: *const Stream, f: *const [4]u8) Frame {
    var v: Frame = undefined;
    for (0..s.channels) |ch| {
        v[ch] = if (s.bits == 8)
            @as(i16, @as(i16, f[ch]) - 128) << 8
        else
            std.mem.readInt(i16, f[ch * 2 ..][0..2], .little);
    }
    if (s.channels == 1) v[1] = v[0];
    return v;
}

// Bytes not yet heard, in the program format
pub fn queued(program: *const anyopaque, handle: i32) Error!usize {
    const s = try mine(program, handle);
    tasks.soundLock();
    _ = tick();
    const frames = pendingFrames(s);
    tasks.soundUnlock();
    var in_frames = frames * s.in_rate / s.rate.raw;
    if (s.rs.on) in_frames += s.rs.count -| s.rs.pos;
    return @intCast(in_frames * (s.channels * s.bits / 8));
}

// Sound lock held: card-rate frames of the stream in its ring
// and in the card
fn pendingFrames(s: *const Stream) u64 {
    return (s.wr.load(.acquire) -% s.rd.raw) + (s.end -| heard);
}

// Plays what is queued, then ends: at once if drop, when a
// signal ends the wait, or after that time and 2 s (a
// card that stops playing, or changes)
pub fn close(program: *const anyopaque, handle: i32, drop: bool) Error!void {
    _ = try mine(program, handle);
    var s = untilIdle(program, handle) orelse return;
    if (!drop) {
        s.writing = true; // other threads wait
        drain(program, handle);
        s = mine(program, handle) catch return; // closed meanwhile
        s.writing = false;
    }
    release(s);
}

fn drain(program: *const anyopaque, handle: i32) void {
    var s = mine(program, handle) catch return;
    // Zeros past the last frame bring it out of the resampler:
    var zeros: usize = if (s.rs.on) s.rs.reach else 0;
    tasks.soundLock();
    const ahead = pendingFrames(s) + zeros * 2 + (s.rs.count -| s.rs.pos);
    tasks.soundUnlock();
    const until = platform.clock.millis() + ahead * 1000 / s.rate.raw + 2000;
    while (true) {
        const ready = atCardRate(s);
        if (ready and s.rs.on) {
            resample(s);
            if (zeros > 0) {
                if (window_frames - s.rs.count < zeros) compact(&s.rs);
                const n = @min(zeros, window_frames - s.rs.count);
                @memset(s.rs.window[s.rs.count..][0..n], .{ 0, 0 });
                s.rs.count += n;
                zeros -= n;
                if (n > 0) continue;
            }
        }
        const window_done = zeros == 0 and (!s.rs.on or s.rs.pos + s.rs.reach >= s.rs.count);
        tasks.soundLock();
        _ = tick();
        const left = pendingFrames(s);
        tasks.soundUnlock();
        if ((ready and left == 0 and window_done) or platform.clock.millis() >= until) return;
        if (!pause(5)) return;
        s = mine(program, handle) catch return;
    }
}

// Its other threads are gone (tasks.programEnded): no wait
pub fn programEnded(program: *const anyopaque) void {
    for (&streams) |*s| {
        if (s.used and s.program == program) release(s);
    }
}

pub fn setVolume(percent: u32) Error!void {
    try haveCard();
    tasks.soundLock();
    defer tasks.soundUnlock();
    volume = @min(percent, 100);
    if (card_on) card_now.set_volume(card_now.ctx, volume);
}

// MIXER= (CONFIG.md); false: not a valid value
pub fn startMixer(text: []const u8) bool {
    const t = std.mem.trim(u8, text, " \t");
    if (std.ascii.eqlIgnoreCase(t, "false")) {
        mixing = false;
        rate_fixed = 0;
        rate_min = 0;
    } else if (!std.ascii.eqlIgnoreCase(t, "true")) return false;
    return true;
}

// SOUNDRATE= (CONFIG.md); false: not a valid value
pub fn startRate(text: []const u8) bool {
    const r = parseRate(text) orelse return false;
    if (!mixing) return true;
    rate_fixed = r.fixed;
    rate_min = r.min;
    return true;
}

const Rate = struct { fixed: u32 = 0, min: u32 = 0 };

fn parseRate(text: []const u8) ?Rate {
    const t = std.mem.trim(u8, text, " \t");
    var r: Rate = .{};
    if (std.ascii.startsWithIgnoreCase(t, "first")) {
        const rest = std.mem.trim(u8, t[5..], " \t");
        if (rest.len > 0) {
            if (rest[0] != ',') return null;
            r.min = std.fmt.parseInt(u32, std.mem.trim(u8, rest[1..], " \t"), 10) catch return null;
        }
    } else r.fixed = std.fmt.parseInt(u32, t, 10) catch return null;
    if (@max(r.fixed, r.min) > 192_000 or (r.fixed != 0 and r.fixed < 8000)) return null;
    return r;
}

// MIXER= and SOUNDRATE= while running (admins): mixing for the
// next open, the rate from the next start of the card
pub fn configure(mixer: bool, rate: []const u8) Error!void {
    if (!perm.isAdmin()) return error.AccessDenied;
    const r = parseRate(rate) orelse return error.InvalidArgument;
    tasks.soundLock();
    defer tasks.soundUnlock();
    mixing = mixer;
    rate_fixed = if (mixer) r.fixed else 0;
    rate_min = if (mixer) r.min else 0;
}

// THE OUTPUTS
// The ways the sound card plays, then each USB output. IDs: the
// kind, the second USB one usb2.

const output_names = [_][]const u8{ "auto", "both", "headphones", "speakers", "usb" };

pub const max_id = 32;
const any_usb = std.math.maxInt(u32);

// SNDOUTPUT= (CONFIG.md): the ID, how the sound card plays (HDA
// asks it), and the USB output (its number, any, or 0)
var output: [max_id]u8 = "auto".* ++ [_]u8{0} ** (max_id - 4);
var output_len: usize = 4;
pub var output_mode: u32 = abi.sound_output.auto;
var output_usb: u32 = any_usb;

// False: not a valid value. A USB output may come later.
pub fn startOutput(text: []const u8) bool {
    const t = std.mem.trim(u8, text, " \t");
    if (t.len > max_id) return false;
    var mode: u32 = abi.sound_output.auto;
    var usb: u32 = 0;
    if (std.ascii.startsWithIgnoreCase(t, "usb")) {
        usb = if (t.len == 3) 1 else std.fmt.parseInt(u32, t[3..], 10) catch return false;
        if (usb == 0 or (usb == 1 and t.len > 3) or usb == any_usb) return false;
    } else {
        mode = for (output_names[0..4], 0..) |n, i| {
            if (std.ascii.eqlIgnoreCase(t, n)) break @intCast(i);
        } else return false;
        if (mode == abi.sound_output.auto) usb = any_usb;
    }
    @memcpy(output[0..t.len], t);
    output_len = t.len;
    output_mode = mode;
    output_usb = usb;
    return true;
}

// At once, also while programs play
pub fn setOutput(id: []const u8) Error!void {
    if (!perm.isAdmin()) return error.AccessDenied;
    tasks.soundLock();
    defer tasks.soundUnlock();
    if (!startOutput(id)) return error.InvalidArgument;
    refused = 0;
}

pub fn getOutput() Error![]const u8 {
    try haveCard();
    return output[0..output_len];
}

// The index-th output; false past the last
pub fn outputInfo(index: u32, to: *abi.SoundDeviceInfo) bool {
    var left = index;
    if (drivers.sound_card) |c| {
        if (left < 3) {
            describe(to, left + 1, output_names[left + 1], c);
            return true;
        }
        left -= 3;
    }
    var number: u32 = 0;
    for (drivers.usb_outputs) |entry| {
        const c = entry orelse continue;
        number += 1;
        if (number != left + 1) continue;
        var buf: [max_id]u8 = undefined;
        const id = if (number == 1) "usb" else std.fmt.bufPrint(&buf, "usb{d}", .{number}) catch "usb";
        describe(to, abi.sound_output.usb, id, c);
        return true;
    }
    return false;
}

fn describe(to: *abi.SoundDeviceInfo, kind: u32, id: []const u8, c: *const drv.SoundCard) void {
    to.* = .{ .kind = kind, .id_len = @intCast(id.len), .plugged = 1 };
    @memcpy(to.id[0..id.len], id);
    const n = @min(c.name_len, to.name.len);
    @memcpy(to.name[0..n], c.name[0..n]);
    to.name_len = n;
}

// VOLUME= in SYSTEM.CFG: the level from startup on (a card
// applies it when it starts)
pub fn startVolume(percent: u32) void {
    volume = @min(percent, 100);
    if (drivers.sound_card) |c| c.set_volume(c.ctx, volume);
}

pub fn getVolume() Error!u32 {
    try haveCard();
    return volume;
}

// A stream volume, 0-100: linear, under the card volume
pub fn setStreamVolume(program: *const anyopaque, handle: i32, percent: u32) Error!void {
    const s = try mine(program, handle);
    s.volume = @min(percent, 100);
    tasks.soundLock();
    defer tasks.soundUnlock();
    s.gain = @intCast(@as(u32, 1 << 16) * s.volume / 100);
}

pub fn streamVolume(program: *const anyopaque, handle: i32) Error!u32 {
    return (try mine(program, handle)).volume;
}

// THE RESAMPLER
// A Kaiser-windowed sinc, 64 zero crossings each side (about
// 80 dB), cutoff at 96% of the lower Nyquist rate. Fixed
// point (no FPU in ZDOS), 32-bit steps for the BIOS edition.

const crossings = 64;
const phases = 128;
const table_len = crossings * phases;
const cutoff_q16 = 62_915;

const sinc_table: [table_len + 1]i32 = blk: {
    @setEvalBranchQuota(100_000_000);
    const beta: f64 = 7.857;
    const base = besselI0(beta);
    var t: [table_len + 1]i32 = undefined;
    for (0..table_len) |i| {
        const x = @as(f64, @floatFromInt(i)) / phases;
        const u = x / crossings;
        const w = besselI0(beta * @sqrt(1 - u * u)) / base;
        const s: f64 = if (i == 0) 1 else @sin(std.math.pi * x) / (std.math.pi * x);
        t[i] = @intFromFloat(@round(s * w * (1 << 22)));
    }
    t[table_len] = 0;
    break :blk t;
};

fn besselI0(x: f64) f64 {
    var sum: f64 = 1;
    var term: f64 = 1;
    var k: f64 = 1;
    while (term > sum * 1e-15) : (k += 1) {
        const h = x / (2 * k);
        term *= h * h;
        sum += term;
    }
    return sum;
}

fn cutoffOf(from: u32, to: u32) u64 {
    return if (to < from) @as(u64, cutoff_q16) * to / from else cutoff_q16;
}

fn reachOf(from: u32, to: u32) usize {
    return @intCast((crossings << 16) / cutoffOf(from, to) + 1);
}

pub fn setupResampler(r: *Resampler, from: u32, to: u32, window: [*]Frame) void {
    const fc = cutoffOf(from, to);
    const step = (@as(u64, from) << 32) / to;
    const reach = reachOf(from, to);
    r.* = .{
        .on = true,
        .window = window,
        // Zeros before the first frame:
        .count = reach,
        .pos = reach,
        .step_int = @intCast(step >> 32),
        .step_frac = @truncate(step),
        .reach = reach,
        .scale = fc * phases,
        .gain = @intCast(fc),
    };
    @memset(window[0..reach], .{ 0, 0 });
}

// Outputs into the ring while the window holds the taps and
// the ring has room
fn resample(s: *Stream) void {
    const r = &s.rs;
    var wr = s.wr.raw;
    const rd = s.rd.load(.acquire);
    while (r.pos + r.reach < r.count and wr -% rd < s.cap) : (wr +%= 1) {
        s.ring[wr & (s.cap - 1)] = filter(r);
        r.advance();
    }
    s.wr.store(wr, .release);
}

// The output at pos.frac: the taps each side, weighted by
// the table at their distance (scaled by the cutoff); the
// table position u (16.16) steps by scale per tap
pub fn filter(r: *const Resampler) Frame {
    const part: u64 = r.frac >> 16;
    const scale: u32 = @intCast(r.scale);
    var sum = [2]i64{ 0, 0 };
    // Left, from pos down; then right, from pos + 1 up:
    for ([2]u64{ part, 65536 - part }, 0..) |d, side| {
        var u: u32 = @intCast((d * r.scale) >> 16);
        var k: usize = 0;
        while (k < r.reach) : (k += 1) {
            const i = u >> 16;
            if (i >= table_len) break;
            const a = sinc_table[i];
            const c = a + (((sinc_table[i + 1] - a) * @as(i32, @intCast((u >> 4) & 0xFFF))) >> 12);
            const f = if (side == 0) r.window[r.pos - k] else r.window[r.pos + 1 + k];
            sum[0] += @as(i64, c) * f[0];
            sum[1] += @as(i64, c) * f[1];
            u += scale;
        }
    }
    var v: Frame = undefined;
    for (0..2) |ch| {
        const x = (sum[ch] * r.gain + (1 << 37)) >> 38;
        v[ch] = @intCast(std.math.clamp(x, -32768, 32767));
    }
    return v;
}

// Frames before the first tap still needed leave the window
pub fn compact(r: *Resampler) void {
    const from = @min(r.pos + 1 - r.reach, r.count);
    if (from == 0) return;
    const n = r.count - from;
    std.mem.copyForwards(Frame, r.window[0..n], r.window[from..r.count]);
    r.count = n;
    r.pos -= from;
}

// THE MIX (SOUND LOCK)

// From sound calls of programs
fn pump() void {
    tasks.soundLock();
    defer tasks.soundUnlock();
    _ = tick();
}

const Mode = enum { off, on };

fn tick() Mode {
    if (live_count == 0) {
        // On without a stream (an open failed after starting it):
        if (card_on) card_now.stop(card_now.ctx);
        card_on = false;
        return .off;
    }
    const to = wantedCard();
    if (!card_on or (to != null and to != card_now)) {
        // No card at all: off until one is plugged in
        if (!changeCard()) return if (card_on) .on else .off;
    } else leaving.store(false, .release);
    mix(card_now, sync(card_now));
    return .on;
}

// To the card wanted, once the one on has played out (within a
// second). False: not yet, or no card starts.
fn changeCard() bool {
    if (card_on) {
        if (!leaving.raw) {
            leave_until = platform.clock.millis() + 1000;
            leaving.store(true, .release);
        }
        const q = sync(card_now);
        const waiting = for (&streams) |*s| {
            if (s.live and s.wr.load(.acquire) != s.rd.raw) break true;
        } else false;
        if ((waiting or q > 0) and platform.clock.millis() < leave_until) {
            mix(card_now, q);
            return false;
        }
    }
    startCard() catch return false;
    return true;
}

// Frames the card holds; heard moves on to match (head too,
// where the driver skipped ahead of a card that ran dry)
fn sync(c: *const drv.SoundCard) u64 {
    const q: u64 = c.queued(c.ctx) / 4;
    if (q <= head - heard) heard = @max(heard, head - q) else head = heard + q;
    return q;
}

// The card topped up toward lead. A stream in step but short
// is waited for while the card holds more than the floor;
// below it, the rest go on (that stream skips).
fn mix(c: *const drv.SoundCard, q: u64) void {
    const rate = out_rate.raw;
    // What is left for a card before this one is dropped:
    for (&streams) |*s| {
        if (!s.live) continue;
        const wr = s.wr.load(.acquire); // first: the writer may follow now
        if (s.rate.load(.acquire) != rate) s.rd.store(wr, .release);
    }
    const lead = @min(@as(u64, rate) * lead_ms / 1000, lead_bytes / 4);
    if (q >= lead) return;
    var most: u64 = 0;
    var least: u64 = std.math.maxInt(u64);
    for (&streams) |*s| {
        if (!s.live) continue;
        const have: u64 = s.wr.load(.acquire) -% s.rd.raw;
        most = @max(most, have);
        if (have > 0 or s.in_step) least = @min(least, have);
    }
    if (most == 0) {
        flowing = false;
        return;
    }
    // Ran dry while playing: a deeper floor from now on:
    if (q == 0 and flowing) floor_ms = @min(floor_ms + 5, floor_max_ms);
    const must = (@as(u64, rate) * floor_ms / 1000) -| q;
    const n = @min(lead - q, @max(least, must), most);
    if (n == 0 or (must == 0 and n < rate / 1000)) return;
    var done: u64 = 0;
    while (done < n) {
        const m: usize = @intCast(@min(n - done, mix_frames));
        @memset(acc[0..m], .{ 0, 0 });
        for (&streams) |*s| {
            s.took = 0;
            if (!s.live) continue;
            const rd = s.rd.raw;
            const t = @min(s.wr.load(.acquire) -% rd, m);
            if (s.applied == 1 << 16 and s.gain == 1 << 16) {
                for (acc[0..t], 0..) |*a, k| {
                    const f = s.ring[(rd +% k) & (s.cap - 1)];
                    a[0] += f[0];
                    a[1] += f[1];
                }
            } else {
                const ramp: i32 = @intCast(@max(1, (1 << 16) * 100 / rate));
                for (acc[0..t], 0..) |*a, k| {
                    const f = s.ring[(rd +% k) & (s.cap - 1)];
                    const g = s.applied;
                    a[0] += (@as(i32, f[0]) * g) >> 16;
                    a[1] += (@as(i32, f[1]) * g) >> 16;
                    s.applied = if (g < s.gain) @min(g + ramp, s.gain) else @max(g - ramp, s.gain);
                }
            }
            s.rd.store(rd +% t, .release);
            s.took = t;
            s.in_step = t == m;
        }
        for (out[0..m], acc[0..m]) |*o, a| {
            o[0] = @intCast(std.math.clamp(a[0], -32768, 32767));
            o[1] = @intCast(std.math.clamp(a[1], -32768, 32767));
        }
        const bytes = std.mem.sliceAsBytes(out[0..m]);
        var at: usize = 0;
        while (at < bytes.len) {
            const w = c.write(c.ctx, bytes[at..].ptr, bytes.len - at);
            if (w == 0) break;
            at += w;
        }
        head += m;
        _ = sync(c); // a driver skip moves the block on
        const start = head - m;
        for (&streams) |*s| {
            if (s.live and s.took > 0) s.end = start + s.took;
        }
        done += m;
    }
    flowing = true;
}

fn mixMain(_: usize) callconv(.c) noreturn {
    var next = platform.clock.nanos();
    while (true) {
        const seen = starts.load(.acquire);
        tasks.soundLock();
        const mode = tick();
        const recording = record.tick();
        tasks.soundUnlock();
        // Until a program opens the card (no wake-up lost: the
        // count is checked again before sleeping):
        if (mode == .off and !recording) {
            _ = tasks.waitObjectSince(&start_waiters, null, &starts, seen);
            next = platform.clock.nanos();
            continue;
        }
        next += if (live_count > 1) period_ns else 2 * period_ns;
        const now = platform.clock.nanos();
        if (next < now) next = now; // late: on from now
        _ = tasks.sleepUntil(next);
    }
}
