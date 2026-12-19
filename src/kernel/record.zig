// Recording: a card input into a ring per recording,
// resampled as it is read where the rates differ. The task
// SOUND empties the cards every 10 ms, as do recording calls.
//
// LOCKS
// As in sound.zig: the table under the kernel lock, the card
// and ring writes under the sound lock. A reader converts
// without either, its recording marked reading.
const std = @import("std");
const abi = @import("abi.zig");
const drv = @import("drv.zig");
const drivers = @import("drivers.zig");
const perm = @import("perm.zig");
const sound = @import("sound.zig");
const tasks = @import("tasks.zig");
const platform = @import("../platform.zig");

pub const Error = sound.Error || error{NotConnected};

const Frame = sound.Frame;

const max_recordings = 8;
const ring_ms = 680; // at least; more is lost if not read
const block_frames = 512;

// THE CARDS (SOUND LOCK)

// What each sound_inputs card records, one input at a time
const Card = struct { users: u32 = 0, kind: u32 = 0, rate: u32 = 0 };
var cards: [drivers.max_sound_inputs]Card = @splat(.{});
var volume: u32 = 60;
var block: [block_frames]Frame = undefined;

// THE RECORDINGS (KERNEL LOCK)

const Recording = struct {
    used: bool = false,
    gen: u32 = 0,
    program: ?*const anyopaque = null, // api.Program
    card: usize = 0,
    rate: u32 = 0,
    channels: u32 = 0,
    bits: u32 = 0,
    pages: ?[*]align(4096) u8 = null, // ring, then window
    page_count: usize = 0,
    ring: [*]Frame = undefined,
    cap: usize = 0, // a power of two
    // Frame counts, wrapping:
    rd: std.atomic.Value(usize) = .init(0), // the reader
    wr: std.atomic.Value(usize) = .init(0), // the card
    live: bool = false, // sound lock
    reading: bool = false, // kernel lock
    rs: sound.Resampler = .{},

    fn frameBytes(r: *const Recording) usize {
        return r.channels * r.bits / 8;
    }
};

var recordings = [_]Recording{.{}} ** max_recordings;

// Handles as in sound.zig, bit 7 set in the slot byte
const slot_base = 0x81;

pub fn owns(handle: i32) bool {
    return handle > 0 and handle & 0x80 != 0;
}

fn mine(program: *const anyopaque, handle: i32) Error!*Recording {
    if (!owns(handle)) return error.InvalidHandle;
    const h: u32 = @intCast(handle);
    const slot = (h & 0xFF) -% slot_base;
    if (slot >= max_recordings) return error.InvalidHandle;
    const r = &recordings[slot];
    if (!r.used or r.program != program or r.gen & 0x7F_FFFF != h >> 8) return error.InvalidHandle;
    return r;
}

// id: the input, empty for the one set
pub fn open(program: *const anyopaque, id: []const u8, rate: u32, channels: u32, bits: u32) Error!i32 {
    if (sourceAt(0) == null) return error.NotSupported;
    if (rate < 8000 or rate > 192_000 or (channels != 1 and channels != 2) or (bits != 8 and bits != 16)) return error.InvalidArgument;
    const slot = for (&recordings, 0..) |*r, i| {
        if (!r.used) break i;
    } else return error.AccessDenied;
    const r = &recordings[slot];
    {
        tasks.soundLock();
        defer tasks.soundUnlock();
        const from = try find(if (id.len == 0) input[0..input_len] else id);
        const c = &cards[from.card];
        if (c.users == 0) try startCard(from, rate) else if (c.kind != from.kind) return error.AccessDenied;
        errdefer if (c.users == 0) stopCard(from.card);
        // The ring in whole pages, the window after it:
        const cap = std.math.ceilPowerOfTwoAssert(usize, c.rate * ring_ms / 1000);
        const resampled = rate != c.rate;
        const ring_bytes = cap * @sizeOf(Frame);
        const window_bytes: usize = if (resampled) sound.window_frames * @sizeOf(Frame) else 0;
        const count = (ring_bytes + window_bytes) / 4096;
        const pages = platform.memory.allocPages(count, false) orelse return error.OutOfMemory;
        const gen = r.gen +% 1;
        r.* = .{
            .used = true,
            .gen = gen,
            .program = program,
            .card = from.card,
            .rate = rate,
            .channels = channels,
            .bits = bits,
            .pages = pages,
            .page_count = count,
            .ring = @ptrCast(@alignCast(pages)),
            .cap = cap,
            .live = true,
        };
        if (resampled) sound.setupResampler(&r.rs, c.rate, rate, @ptrCast(@alignCast(pages + ring_bytes)));
        c.users += 1;
    }
    sound.wakeTask();
    return @intCast((r.gen & 0x7F_FFFF) << 8 | @as(u32, @intCast(slot + slot_base)));
}

// Sound lock held, the card idle
fn startCard(from: Source, rate: u32) Error!void {
    const d = drivers.sound_inputs[from.card];
    const want: u32 = if (rate == 44_100) 44_100 else 48_000;
    const got = for ([_]u32{ want, 48_000, 44_100, 32_000, 16_000, 8_000 }) |r| {
        if (d.start(d.ctx, from.kind, r)) break r;
    } else return error.AccessDenied; // busy (an SB16 that plays)
    d.set_volume(d.ctx, volume);
    cards[from.card] = .{ .kind = from.kind, .rate = got };
}

fn stopCard(card: usize) void {
    const d = drivers.sound_inputs[card];
    d.stop(d.ctx);
}

// THE INPUTS
// Every kind per card, in the order the cards registered.
// IDs: the kind, the second one with a number (line2).

const Source = struct { card: usize, kind: u32 };

const kind_names = [_][]const u8{ "auto", "headset", "builtin", "line", "usb" };

const max_id = 32;

fn has(card: usize, kind: u32) bool {
    return drivers.sound_inputs[card].inputs & @as(u32, 1) << @intCast(kind) != 0;
}

fn idOf(s: Source, buf: *[max_id]u8) []const u8 {
    var number: usize = 1;
    for (0..s.card) |c| number += @intFromBool(has(c, s.kind));
    const name = kind_names[s.kind];
    if (number == 1) return name;
    return std.fmt.bufPrint(buf, "{s}{d}", .{ name, number }) catch name;
}

fn sourceAt(index: usize) ?Source {
    var left = index;
    for (0..drivers.sound_input_count) |card| {
        for (1..kind_names.len) |k| {
            const kind: u32 = @intCast(k);
            if (!has(card, kind)) continue;
            if (left == 0) return .{ .card = card, .kind = kind };
            left -= 1;
        }
    }
    return null;
}

// Sound lock held
fn isPlugged(s: Source) bool {
    const d = drivers.sound_inputs[s.card];
    return d.plugged(d.ctx, s.kind);
}

// Sound lock held. auto: the first one with something plugged in.
fn find(id: []const u8) Error!Source {
    if (std.ascii.eqlIgnoreCase(id, "auto")) {
        for ([_]u32{ drv.sound_input.usb, drv.sound_input.headset, drv.sound_input.builtin, drv.sound_input.line }) |kind| {
            for (0..drivers.sound_input_count) |card| {
                const s: Source = .{ .card = card, .kind = kind };
                if (has(card, kind) and isPlugged(s)) return s;
            }
        }
        return error.NotConnected;
    }
    var buf: [max_id]u8 = undefined;
    var i: usize = 0;
    while (sourceAt(i)) |s| : (i += 1) {
        if (std.ascii.eqlIgnoreCase(idOf(s, &buf), id)) return s;
    }
    return error.NotConnected;
}

// The index-th input; false past the last
pub fn info(index: u32, out: *abi.SoundDeviceInfo) bool {
    describe(sourceAt(index) orelse return false, out);
    return true;
}

// The input of a recording
pub fn recordedInput(program: *const anyopaque, handle: i32, out: *abi.SoundDeviceInfo) Error!void {
    const r = try mine(program, handle);
    describe(.{ .card = r.card, .kind = cards[r.card].kind }, out);
}

fn describe(s: Source, out: *abi.SoundDeviceInfo) void {
    const d = drivers.sound_inputs[s.card];
    tasks.soundLock();
    const plugged = isPlugged(s);
    tasks.soundUnlock();
    out.* = .{ .kind = s.kind, .plugged = @intFromBool(plugged) };
    var buf: [max_id]u8 = undefined;
    const id = idOf(s, &buf);
    @memcpy(out.id[0..id.len], id);
    out.id_len = @intCast(id.len);
    const n = @min(d.name_len, out.name.len);
    @memcpy(out.name[0..n], d.name[0..n]);
    out.name_len = n;
}

// Memory freed; the last one stops the card
fn release(r: *Recording) void {
    tasks.soundLock();
    if (r.live) {
        r.live = false;
        cards[r.card].users -= 1;
        if (cards[r.card].users == 0) stopCard(r.card);
    }
    tasks.soundUnlock();
    if (r.pages) |p| platform.memory.freePages(p, r.page_count);
    r.pages = null;
    r.program = null;
    r.used = false;
}

// FROM THE CARDS (SOUND LOCK)

// False: nothing records
pub fn tick() bool {
    var any = false;
    for (drivers.sound_inputs[0..drivers.sound_input_count], 0..) |d, card| {
        if (cards[card].users == 0) continue;
        any = true;
        while (true) {
            const n = d.read(d.ctx, @ptrCast(&block), @sizeOf(@TypeOf(block))) / @sizeOf(Frame);
            for (&recordings) |*r| {
                if (r.live and r.card == card) store(r, block[0..n]);
            }
            if (n < block_frames) break;
        }
    }
    return any;
}

// A full ring loses what comes
fn store(r: *Recording, frames: []const Frame) void {
    const wr = r.wr.raw;
    const n = @min(frames.len, r.cap - (wr -% r.rd.load(.acquire)));
    for (frames[0..n], 0..) |f, i| r.ring[(wr +% i) & (r.cap - 1)] = f;
    r.wr.store(wr +% n, .release);
}

fn pump() void {
    tasks.soundLock();
    defer tasks.soundUnlock();
    _ = tick();
}

// THE READERS

// What is recorded, at least a frame: the bytes; 0 if a signal
// ended the wait
pub fn read(program: *const anyopaque, handle: i32, buf: []u8) Error!usize {
    const size = (try mine(program, handle)).frameBytes();
    if (buf.len < size) return error.InvalidArgument;
    const r = untilIdle(program, handle) orelse return 0;
    r.reading = true;
    const held = tasks.dropKernel();
    const n = fetch(r, buf);
    if (held) _ = tasks.enterKernel();
    r.reading = false;
    if (n == 0 and gone(r)) return error.NotConnected;
    return n;
}

// The device was pulled out
fn gone(r: *const Recording) bool {
    return !has(r.card, cards[r.card].kind);
}

// The recording once no other thread reads it; null if it was
// closed meanwhile, or a signal ended the wait
fn untilIdle(program: *const anyopaque, handle: i32) ?*Recording {
    while (true) {
        const r = mine(program, handle) catch return null;
        if (!r.reading) return r;
        if (!sound.pause(1)) return null;
    }
}

// The read work, without the kernel lock
fn fetch(r: *Recording, buf: []u8) usize {
    const size = r.frameBytes();
    while (true) {
        pump();
        var n: usize = 0;
        while (n + size <= buf.len) : (n += size) {
            encode(r, next(r) orelse break, buf[n..][0..size]);
        }
        if (n > 0) return n;
        if (gone(r) or !tasks.sleep(5)) return 0;
    }
}

fn next(r: *Recording) ?Frame {
    if (r.rs.on) {
        if (r.rs.pos + r.rs.reach >= r.rs.count and !refill(r)) return null;
        const f = sound.filter(&r.rs);
        r.rs.advance();
        return f;
    }
    const rd = r.rd.raw;
    if (r.wr.load(.acquire) == rd) return null;
    const f = r.ring[rd & (r.cap - 1)];
    r.rd.store(rd +% 1, .release);
    return f;
}

// The ring into the window; false: too little for an output
fn refill(r: *Recording) bool {
    if (sound.window_frames - r.rs.count < block_frames) sound.compact(&r.rs);
    const rd = r.rd.raw;
    const n = @min(sound.window_frames - r.rs.count, r.wr.load(.acquire) -% rd);
    for (r.rs.window[r.rs.count..][0..n], 0..) |*f, i| f.* = r.ring[(rd +% i) & (r.cap - 1)];
    r.rd.store(rd +% n, .release);
    r.rs.count += n;
    return r.rs.pos + r.rs.reach < r.rs.count;
}

// One channel: both averaged; 8 bits are unsigned
fn encode(r: *const Recording, f: Frame, to: []u8) void {
    const mono: i16 = @intCast((@as(i32, f[0]) + f[1]) >> 1);
    for (0..r.channels) |ch| {
        const v = if (r.channels == 1) mono else f[ch];
        if (r.bits == 8) {
            to[ch] = @intCast((v >> 8) + 128);
        } else std.mem.writeInt(i16, to[ch * 2 ..][0..2], v, .little);
    }
}

// Bytes a read gives without waiting
pub fn available(program: *const anyopaque, handle: i32) Error!usize {
    const r = try mine(program, handle);
    if (gone(r)) return error.NotConnected;
    pump();
    var frames: u64 = r.wr.load(.acquire) -% r.rd.load(.acquire);
    if (r.rs.on) frames = (frames + r.rs.count -| (r.rs.pos + r.rs.reach)) * r.rate / cards[r.card].rate;
    return @intCast(frames * r.frameBytes());
}

pub fn close(program: *const anyopaque, handle: i32) Error!void {
    _ = try mine(program, handle);
    release(untilIdle(program, handle) orelse return);
}

// Its other threads are gone: no wait
pub fn programEnded(program: *const anyopaque) void {
    for (&recordings) |*r| {
        if (r.used and r.program == program) release(r);
    }
}

// SETTINGS

// SNDINPUT= (CONFIG.md): an ID or auto, for the next recording
var input: [max_id]u8 = "auto".* ++ [_]u8{0} ** (max_id - 4);
var input_len: usize = 4;

// Any ID: a card may come later. False: not a valid value
pub fn startInput(text: []const u8) bool {
    const t = std.mem.trim(u8, text, " \t");
    if (t.len == 0 or t.len > max_id) return false;
    @memcpy(input[0..t.len], t);
    input_len = t.len;
    return true;
}

pub fn setInput(id: []const u8) Error!void {
    if (!perm.isAdmin()) return error.AccessDenied;
    if (id.len == 0 or id.len > max_id) return error.InvalidArgument;
    tasks.soundLock();
    defer tasks.soundUnlock();
    if (!std.ascii.eqlIgnoreCase(id, "auto")) _ = find(id) catch return error.InvalidArgument;
    _ = startInput(id);
}

pub fn getInput() Error![]const u8 {
    if (sourceAt(0) == null) return error.NotSupported;
    return input[0..input_len];
}

// RECVOLUME=
pub fn startVolume(percent: u32) void {
    volume = @min(percent, 100);
}

pub fn setVolume(percent: u32) Error!void {
    if (sourceAt(0) == null) return error.NotSupported;
    tasks.soundLock();
    defer tasks.soundUnlock();
    volume = @min(percent, 100);
    for (drivers.sound_inputs[0..drivers.sound_input_count], 0..) |d, card| {
        if (cards[card].users > 0) d.set_volume(d.ctx, volume);
    }
}

pub fn getVolume() Error!u32 {
    if (sourceAt(0) == null) return error.NotSupported;
    return volume;
}
