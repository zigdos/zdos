// THE MIXER: one thread per program mixes every playing buffer
// (volume, pan, frequency by linear interpolation, 3D) into the
// primary buffer's format and gives it to ZDOS's sound in 10 ms
// blocks, at most 3 ahead: about 30-40 ms from a buffer's write
// cursor to the ear. At DSSCL_WRITEPRIMARY it plays the primary
// buffer, as the program writes it. No card: the clock's pace.
const std = @import("std");
const zdos = @import("zdos");
const ds = @import("../dsound.zig");
const buffer = @import("buffer.zig");
const space = @import("space.zig");
const Buffer = buffer.Buffer;
const K = ds.K;
const cc = ds.cc;

pub var lock: ds.Lock = .{};
// the secondary buffers alive:
pub var buffers: std.ArrayListUnmanaged(*Buffer) = .empty;
var devices: u32 = 0;
pub var write_primary: u32 = 0; // devices at WRITEPRIMARY
pub var priority: u32 = 0; // devices at PRIORITY or above

const ahead = 3;
const max_block = ds.DSBFREQUENCY_MAX / 100;
var acc: [max_block * 2]i32 = undefined;
var out: [max_block * 2 * 2]u8 = undefined;

var thread: usize = 0;
var wake: usize = 0;
var stopping: std.atomic.Value(bool) = .init(false);
var reformat = false;

// THE OUTPUT: the card's (8 or 16 bits), or the clock's

var handle: i32 = -1;
// frames given since the output opened:
pub var out_frames: u64 = 0;
// the clock's output: when frame 0 was heard
var base_ns: u64 = 0;

fn fmt() ds.Format {
    return buffer.primary.fmt;
}

fn cardFrame() u32 {
    const f = fmt();
    return f.channels * @as(u32, if (f.kind == .u8) 1 else 2);
}

pub fn block() u32 {
    return @max(fmt().rate / 100, 1);
}

fn openOut() void {
    const f = fmt();
    handle = zdos.table().sound.open(f.rate, f.channels, if (f.kind == .u8) 8 else 16);
    out_frames = 0;
    base_ns = zdos.nanos();
}

fn closeOut() void {
    if (handle >= 0) zdos.table().sound.close(handle, true);
    handle = -1;
}

// Frames given and not yet heard
pub fn queued() u64 {
    if (handle >= 0) return zdos.table().sound.queued(handle) / cardFrame();
    const rate = fmt().rate;
    const now = zdos.nanos();
    const heard = (now -| base_ns) * rate / std.time.ns_per_s;
    if (heard >= out_frames) {
        // ran dry: frame out_frames is heard now:
        base_ns = now -| out_frames * std.time.ns_per_s / rate;
        return 0;
    }
    return out_frames - heard;
}

fn give(bytes: []const u8) void {
    if (handle < 0) return;
    var done: usize = 0;
    while (done < bytes.len) {
        const n = zdos.table().sound.write(handle, bytes[done..].ptr, bytes.len - done);
        if (n <= 0) return;
        done += @intCast(n);
    }
}

// DEVICES

pub fn attach() bool {
    lock.take();
    defer lock.give();
    if (devices == 0) {
        if (!buffer.primaryData()) return false;
        wake = K().CreateEventW(null, 0, 0, null);
        stopping.store(false, .release);
        openOut();
        thread = K().CreateThread(null, 0, run, null, 0, null);
        if (thread == 0) {
            closeOut();
            _ = K().CloseHandle(wake);
            return false;
        }
        // THREAD_PRIORITY_TIME_CRITICAL:
        _ = K().SetThreadPriority(thread, 15);
    }
    devices += 1;
    return true;
}

// A device gone: its buffers stop; the last one ends the thread
pub fn detach(owner: usize, level: u32) void {
    lock.take();
    for (buffers.items) |b| if (b.owner == owner and owner != 0) {
        b.playing = false;
        b.ending = false;
        b.owner = 0;
    };
    setLevelLocked(level, 0);
    devices -= 1;
    const last = devices == 0;
    if (last) {
        buffer.primary.playing = false;
        stopping.store(true, .release);
    }
    lock.give();
    if (!last) return;
    _ = K().SetEvent(wake);
    _ = K().WaitForSingleObject(thread, 5000);
    _ = K().CloseHandle(thread);
    _ = K().CloseHandle(wake);
    thread = 0;
    closeOut();
}

fn setLevelLocked(old: u32, new: u32) void {
    if (old == ds.DSSCL_WRITEPRIMARY) write_primary -= 1;
    if (old >= ds.DSSCL_PRIORITY) priority -= 1;
    if (new == ds.DSSCL_WRITEPRIMARY) write_primary += 1;
    if (new >= ds.DSSCL_PRIORITY) priority += 1;
}

pub fn setLevel(old: u32, new: u32) void {
    lock.take();
    setLevelLocked(old, new);
    lock.give();
    poke();
}

// The primary format changed (lock held): the output reopens
pub fn reopen() void {
    reformat = true;
}

pub fn poke() void {
    if (wake != 0) _ = K().SetEvent(wake);
}

fn active() bool {
    if (buffer.primary.playing) return true;
    if (write_primary > 0) return false;
    for (buffers.items) |b| if (b.playing) return true;
    return false;
}

fn run(_: ?*anyopaque) callconv(cc) u32 {
    while (!stopping.load(.acquire)) {
        lock.take();
        if (reformat) {
            reformat = false;
            closeOut();
            openOut();
        }
        const q = queued();
        notifications(q);
        if (!active()) {
            lock.give();
            _ = K().WaitForSingleObject(wake, 50);
            continue;
        }
        const blk = block();
        if (q >= blk * ahead) {
            lock.give();
            const ns = (q - blk * (ahead - 1)) * std.time.ns_per_s / fmt().rate;
            _ = zdos.sleepUntil(zdos.nanos() + @max(ns, std.time.ns_per_ms));
            continue;
        }
        const bytes = mix(blk);
        out_frames += blk;
        lock.give();
        give(bytes);
    }
    return 0;
}

// MIXING (lock held)

fn mix(blk: u32) []const u8 {
    @memset(acc[0 .. blk * 2], 0);
    if (write_primary > 0) {
        if (buffer.primary.playing) one(&buffer.primary, blk);
    } else for (buffers.items) |b| {
        if (b.playing and !b.ending) one(b, blk);
    }
    // the primary buffer's volume and pan: the master's:
    const p = &buffer.primary;
    var gl = space.db(p.volume);
    var gr = gl;
    if (p.pan > 0) gl *= space.db(-p.pan) else gr *= space.db(p.pan);
    const ml: i64 = q16(gl);
    const mr: i64 = q16(gr);
    const f = fmt();
    const cf = cardFrame();
    for (0..blk) |n| {
        const l: i32 = @intCast(std.math.clamp((@as(i64, acc[2 * n]) * ml) >> 16, -32768, 32767));
        const r: i32 = @intCast(std.math.clamp((@as(i64, acc[2 * n + 1]) * mr) >> 16, -32768, 32767));
        const o = out[n * cf ..];
        if (f.channels == 1) put(f.kind, o, (l + r) >> 1) else {
            put(f.kind, o, l);
            put(f.kind, o[cf / 2 ..], r);
        }
    }
    return out[0 .. blk * cf];
}

fn put(k: ds.Kind, o: []u8, s: i32) void {
    if (k == .u8) o[0] = @intCast((s >> 8) + 128) else std.mem.writeInt(i16, o[0..2], @intCast(s), .little);
}

fn q16(g: f32) i32 {
    return @intFromFloat(std.math.clamp(g, 0, 1) * 65536);
}

const Gains = struct { l: i32, r: i32, mono: bool };

// One buffer into the block: its gains and step once a block
fn one(b: *Buffer, blk: u32) void {
    // the primary buffer's volume is the master's (mix's):
    var gl: f32 = if (b.is_primary) 1 else space.db(b.volume);
    var gr = gl;
    var ratio: f32 = 1;
    var mono = false;
    const in3d = b.flags & ds.DSBCAPS_CTRL3D != 0 and b.s3d.mode != space.DS3DMODE_DISABLE;
    if (b.is_primary) {
        // as written:
    } else if (in3d) {
        const pl = space.place(&b.s3d, &space.listener, b.flags & ds.DSBCAPS_MUTE3DATMAXDISTANCE != 0);
        gl *= pl.l;
        gr *= pl.r;
        ratio = pl.ratio;
        mono = true;
    } else if (b.pan > 0) gl *= space.db(-b.pan) else gr *= space.db(b.pan);
    const g = Gains{ .l = q16(gl), .r = q16(gr), .mono = mono };
    const hz: f64 = @as(f64, @floatFromInt(b.hz())) * ratio;
    const step: u64 = @intFromFloat(@max(hz, 1) * 4294967296.0 / @as(f64, @floatFromInt(fmt().rate)));
    b.step = step;
    const n = switch (b.fmt.kind) {
        inline else => |k| switch (b.fmt.channels) {
            1 => into(k, 1, b, g, step, blk),
            else => into(k, 2, b, g, step, blk),
        },
    };
    b.consumed = @min(b.consumed + step * @as(u64, n), 1 << 60);
    if (n < blk) {
        // played once and mixed out: it ends when heard out:
        b.ending = true;
        b.end_out = out_frames + n;
    }
}

inline fn sample(comptime k: ds.Kind, d: [*]const u8, i: usize) i32 {
    return switch (k) {
        .u8 => (@as(i32, d[i]) - 128) << 8,
        .s16 => std.mem.readInt(i16, d[i * 2 ..][0..2], .little),
        .s24 => std.mem.readInt(i24, d[i * 3 ..][0..3], .little) >> 8,
        .s32 => std.mem.readInt(i32, d[i * 4 ..][0..4], .little) >> 16,
        .f32 => blk: {
            const v: f32 = @bitCast(std.mem.readInt(u32, d[i * 4 ..][0..4], .little));
            break :blk @intFromFloat(std.math.clamp(v, -1.0, 1.0) * 32767);
        },
    };
}

// Frames mixed: blk, or fewer where a buffer played once ends
fn into(comptime k: ds.Kind, comptime ch: u32, b: *Buffer, g: Gains, step: u64, blk: u32) u32 {
    const d = b.bytes();
    const frames: u64 = b.frames();
    if (frames == 0) return blk;
    const end = frames << 32;
    var p = b.pos;
    var n: u32 = 0;
    while (n < blk) {
        const i: usize = @intCast(p >> 32);
        var j = i + 1;
        if (j >= frames) j = if (b.looping) 0 else i;
        const f: i32 = @intCast((p >> 17) & 0x7FFF);
        const l0 = sample(k, d, i * ch);
        const l1 = sample(k, d, j * ch);
        var l = l0 + (((l1 - l0) * f) >> 15);
        var r = l;
        if (ch == 2) {
            const r0 = sample(k, d, i * 2 + 1);
            const r1 = sample(k, d, j * 2 + 1);
            r = r0 + (((r1 - r0) * f) >> 15);
            if (g.mono) {
                l = (l + r) >> 1;
                r = l;
            }
        }
        acc[2 * n] += (l * g.l) >> 16;
        acc[2 * n + 1] += (r * g.r) >> 16;
        n += 1;
        p += step;
        if (p >= end) {
            if (!b.looping) {
                b.pos = end - 1;
                return n;
            }
            p %= end;
        }
    }
    b.pos = p;
    return n;
}

// THE CURSORS (lock held), bytes

// Where the ear is: the mixer's read position less what the
// output still holds (in the buffer's frames)
pub fn playCursor(b: *const Buffer, q: u64) u32 {
    const fb = b.fmt.frame();
    if (b.is_primary and write_primary == 0) return @intCast(((out_frames -| q) % @max(b.frames(), 1)) * fb);
    const frames = b.frames();
    if (frames == 0) return 0;
    if (b.ending) {
        const heard = out_frames -| q;
        const left = ((b.end_out -| heard) * b.step) >> 32;
        return @intCast((frames - @min(frames, left)) * fb);
    }
    const lag = @min(b.consumed >> 32, (q * b.step) >> 32) % frames;
    return @intCast(((b.pos >> 32) + frames - lag) % frames * fb);
}

// Where writing is safe: what the mixer reads next
pub fn writeCursor(b: *const Buffer) u32 {
    const fb = b.fmt.frame();
    if (b.is_primary and write_primary == 0) return @intCast((out_frames % @max(b.frames(), 1)) * fb);
    if (b.ending or b.frames() == 0) return 0;
    return @intCast((b.pos >> 32) * fb);
}

// NOTIFICATIONS (lock held): the offsets the ear passed since the
// last look, buffers played once ending when heard out

fn notifications(q: u64) void {
    const heard = out_frames -| q;
    for (buffers.items) |b| if (b.playing) {
        if (b.ending and heard >= b.end_out) {
            fire(b, b.last, b.size());
            b.playing = false;
            b.ending = false;
            b.pos = 0;
            b.consumed = 0;
            b.last = 0;
            stopped(b);
            continue;
        }
        if (b.notifies.len == 0) continue;
        const cur = playCursor(b, q);
        fire(b, b.last, cur);
        b.last = cur;
    };
}

// The offsets in (from, to], wrapping
pub fn fire(b: *const Buffer, from: u32, to: u32) void {
    if (from == to) return;
    for (b.notifies) |n| {
        if (n.dwOffset == buffer.DSBPN_OFFSETSTOP) continue;
        const hit = if (to > from) n.dwOffset > from and n.dwOffset <= to else n.dwOffset > from or n.dwOffset <= to;
        if (hit) _ = K().SetEvent(n.hEventNotify);
    }
}

pub fn stopped(b: *const Buffer) void {
    for (b.notifies) |n| if (n.dwOffset == buffer.DSBPN_OFFSETSTOP) {
        _ = K().SetEvent(n.hEventNotify);
    };
}
