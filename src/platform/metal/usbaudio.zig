// USB microphones and outputs for kernel/usbsound.zig: up to max
// each, the outputs after the microphones. The hot-plug task
// finds them and starts and stops their streams (service, which
// waits for the devices); start and stop only say what is
// wanted. read, write, and queued never wait: they take the
// packets that are done and queue them again.
const std = @import("std");
const platform = @import("../../platform.zig");
const usb = @import("usb.zig");
const memory = @import("memory.zig");
const core = @import("../../drivers/usb/usbcore.zig");
const xhci = core.xhci;
const audio = core.audio;

pub const max = 2;

// One direction of a device
const Port = struct {
    // Who it is, while it stays plugged in (slot 0: none)
    controller: usize = 0,
    slot: u8 = 0,
    attach_id: u32 = 0,
    spec: audio.Stream = .{},
    name: [32]u8 = @splat(0),
    present: std.atomic.Value(bool) = .init(false),
    // Asked by start, stop, and setVolume; what the device has
    want_rate: std.atomic.Value(u32) = .init(0), // 0: stopped
    want_percent: std.atomic.Value(u32) = .init(60),
    rate: u32 = 0,
    percent: u32 = 101,
    // Sound calls work on the stream, or service does
    busy: std.atomic.Value(bool) = .init(false),
    live: bool = false,
    stream: xhci.IsoStream = .{},
    trb_pages: ?[*]align(4096) u8 = null,
    buffers: ?[*]align(4096) u8 = null,
    gain: i32 = 256, // 24.8, for one without a volume control
    // A microphone: bytes read in the front packet; fresh: a new
    // recording, what the stream still holds is old
    offset: usize = 0,
    fresh: std.atomic.Value(bool) = .init(false),
    out: Out = .{},

    fn take(p: *Port) bool {
        return p.busy.cmpxchgStrong(false, true, .acquire, .monotonic) == null;
    }

    fn give(p: *Port) void {
        p.busy.store(false, .release);
    }

    // For service: sound calls let go within microseconds
    fn takeWaiting(p: *Port) void {
        while (!p.take()) {
            if (platform.io.wait) |wait| _ = wait(&released, released.count, 1000) else std.atomic.spinLoopHint();
        }
    }
};

// What an output plays: written into the FIFO, from there into
// packets shortly before they are sent
const Out = struct {
    fifo: ?[*]align(4096) u8 = null,
    // Frame counts; sound lock
    wr: u64 = 0,
    rd: u64 = 0,
    // With busy: FIFO frames in packets not yet sent, those
    // of each packet, and the packets counted as sent
    flying: u64 = 0,
    in_packet: [xhci.IsoStream.max_packets]u16 = undefined,
    seen: u64 = 0,
    // Frames a packet, 32.32, and the fraction not sent yet
    step: u64 = 0,
    part: u64 = 0,
    interval: u6 = 3, // of packets, 2^n * 125 us
    // The pace the device reports
    feedback: xhci.IsoStream = .{},
    feedback_pages: ?[*]align(4096) u8 = null, // TRBs, then buffers
};

var released: platform.IoEvent = .{}; // never signaled: a short sleep
var ports = [_]Port{.{}} ** (max * 2);

const buffer_bytes = 128 * 1024;
const fifo_frames = 16 * 1024;
const ahead_ms = 40; // packets queued
// Silence follows sound only with less than low_ms left, or it
// would come before sound the mix has late; then this much
const low_ms = 4;
const silence_ms = 20;
const feedback_packets = 8;
const feedback_stride = 64;

fn isOut(i: usize) bool {
    return i >= max;
}

// FROM THE SOUND TASK AND SOUND CALLS (THE SOUND LOCK)

pub fn present(i: usize) bool {
    return ports[i].present.load(.acquire);
}

pub fn name(i: usize) []const u8 {
    return std.mem.sliceTo(&ports[i].name, 0);
}

pub fn start(i: usize, rate: u32) bool {
    const p = &ports[i];
    if (!present(i) or !p.spec.can(rate)) return false;
    if (isOut(i)) {
        if (p.out.fifo == null) p.out.fifo = memory.allocPages(fifo_frames * 4 / 4096, false) orelse return false;
        p.out.wr = 0;
        p.out.rd = 0;
    }
    p.fresh.store(true, .release);
    p.want_rate.store(rate, .release);
    usb.wakeHotplug();
    return true;
}

pub fn stop(i: usize) void {
    ports[i].want_rate.store(0, .release);
    usb.wakeHotplug();
}

pub fn setVolume(i: usize, percent: u32) void {
    ports[i].want_percent.store(percent, .release);
    usb.wakeHotplug();
}

// 16-bit stereo frames
pub fn read(i: usize, to: []u8) usize {
    const m = &ports[i];
    if (!m.take()) return 0;
    defer m.give();
    if (!m.live or m.rate != m.want_rate.load(.acquire)) return 0;
    usb.drain(m.controller);
    if (m.fresh.swap(false, .acq_rel)) {
        m.offset = 0;
        while (m.stream.front() != null) m.stream.release();
    }
    const bytes: usize = m.spec.sample_bytes;
    const size = bytes * m.spec.channels;
    var n: usize = 0;
    var again = false;
    while (m.stream.front()) |packet| {
        while (m.offset + size <= packet.len and n + 4 <= to.len) : (m.offset += size) {
            for (0..2) |ch| {
                const at = m.offset + (if (m.spec.channels == 2) ch * bytes else 0);
                // The highest 16 bits:
                const s = std.mem.readInt(i16, packet[at + bytes - 2 ..][0..2], .little);
                const v = std.math.clamp((@as(i32, s) * m.gain) >> 8, -32768, 32767);
                std.mem.writeInt(i16, to[n + ch * 2 ..][0..2], @intCast(v), .little);
            }
            n += 4;
        }
        if (m.offset + size <= packet.len) break; // to is full
        m.offset = 0;
        m.stream.release();
        again = true;
    }
    if (again) kick(m, &m.stream);
    return n;
}

// 16-bit stereo frames: the bytes taken. While the device is
// still being started they wait in the FIFO.
pub fn write(i: usize, data: []const u8) usize {
    const p = &ports[i];
    const o = &p.out;
    const fifo = o.fifo orelse return 0;
    const n: usize = @min(data.len / 4, fifo_frames - @as(usize, @intCast(o.wr - o.rd)));
    const at: usize = @intCast(o.wr % fifo_frames);
    const first = @min(n, fifo_frames - at);
    @memcpy(fifo[at * 4 ..][0 .. first * 4], data[0 .. first * 4]);
    @memcpy(fifo[0 .. (n - first) * 4], data[first * 4 .. n * 4]);
    o.wr += n;
    feed(p);
    return n * 4;
}

// Bytes written and not yet sent
pub fn queued(i: usize) usize {
    const p = &ports[i];
    feed(p);
    return @intCast((p.out.wr - p.out.rd + p.out.flying) * 4);
}

// Packets that were sent, filled again
fn feed(p: *Port) void {
    if (!p.take()) return;
    defer p.give();
    if (!p.live or p.rate != p.want_rate.load(.acquire)) return;
    const o = &p.out;
    const s = &p.stream;
    usb.drain(p.controller);
    const done = s.done.load(.acquire);
    while (o.seen < done) : (o.seen += 1) o.flying -= o.in_packet[@intCast(o.seen % s.packets)];
    followPace(p);
    const bytes: usize = p.spec.sample_bytes;
    const channels: usize = p.spec.channels;
    var any = false;
    const dry = o.flying == 0 or s.taken - done < packetsIn(o, low_ms);
    while (s.room()) |packet| {
        const next = o.part + o.step;
        const frames = @min(@as(usize, @intCast(next >> 32)), packet.len / (bytes * channels));
        const real = @min(frames, @as(usize, @intCast(o.wr - o.rd)));
        if (real < frames and (!dry or s.taken - done >= packetsIn(o, silence_ms))) break;
        o.part = next & 0xFFFF_FFFF;
        const len = frames * bytes * channels;
        @memset(packet[0..len], 0);
        for (0..real) |k| {
            const f = o.fifo.?[@as(usize, @intCast((o.rd + k) % fifo_frames)) * 4 ..][0..4];
            var v = [2]i32{ std.mem.readInt(i16, f[0..2], .little), std.mem.readInt(i16, f[2..4], .little) };
            if (channels == 1) v[0] = (v[0] + v[1]) >> 1;
            for (0..@min(channels, 2)) |ch| {
                // The highest 16 bits:
                const at = (k * channels + ch) * bytes + bytes - 2;
                std.mem.writeInt(i16, packet[at..][0..2], @intCast((v[ch] * p.gain) >> 8), .little);
            }
        }
        o.in_packet[@intCast(s.taken % s.packets)] = @intCast(real);
        o.rd += real;
        o.flying += real;
        s.send(len);
        any = true;
    }
    if (any) kick(p, s);
}

fn packetsIn(o: *const Out, ms: u64) u64 {
    return @max(1, (ms * 8) >> o.interval);
}

// Frames a millisecond as 10.14 in 3 bytes, or 16.16 in 4 (high
// speed: per 125 us); a value far from the rate is ignored
fn followPace(p: *Port) void {
    const o = &p.out;
    if (p.spec.feedback == 0) return;
    const nominal = (@as(u64, p.rate) << 32) / 1000;
    var any = false;
    while (o.feedback.front()) |packet| {
        const pace: u64 = switch (packet.len) {
            3 => @as(u64, std.mem.readInt(u24, packet[0..3], .little)) << 18,
            4 => @as(u64, std.mem.readInt(u32, packet[0..4], .little)) << 16,
            else => 0,
        };
        for ([_]u64{ pace, pace *| 8 }) |x| {
            if (x > nominal - nominal / 8 and x < nominal + nominal / 8) o.step = (x << o.interval) / 8;
        }
        o.feedback.release();
        any = true;
    }
    if (any) kick(p, &o.feedback);
}

fn kick(p: *const Port, stream: *const xhci.IsoStream) void {
    if (usb.controllerAt(p.controller)) |c| c.drv.kickIso(stream);
}

// FROM THE HOT-PLUG TASK (THE STORAGE LOCK)

pub const News = struct { came: bool, index: usize };

// Devices that came and went, streams started and stopped as
// asked: the news, as many as fit
pub fn service(out: []News) usize {
    usb.enter();
    defer usb.leave();
    var n: usize = 0;
    for (&ports, 0..) |*p, i| {
        if (p.slot == 0) continue;
        if (find(p) == null) {
            lose(p);
            if (n < out.len) {
                out[n] = .{ .came = false, .index = i };
                n += 1;
            }
        } else follow(p);
    }
    var ci: usize = 0;
    while (usb.controllerAt(ci)) |c| : (ci += 1) {
        for (1..xhci.MaxSlots + 1) |s| {
            const t = &c.mgr.slots[s];
            if (t.port == 0) continue;
            const device = deviceOf(t) orelse continue;
            for ([2]?*const audio.Stream{ if (device.in) |*x| x else null, if (device.out) |*x| x else null }, 0..) |spec, k| {
                const i = freePort(ports[k * max ..][0..max], ci, @intCast(s)) orelse continue;
                add(&ports[k * max + i], ci, @intCast(s), t, spec orelse continue);
                if (n < out.len) {
                    out[n] = .{ .came = true, .index = k * max + i };
                    n += 1;
                }
            }
        }
    }
    return n;
}

fn deviceOf(t: *const core.DeviceSlotTracker) ?*const audio.Device {
    for (t.interfaces[0..t.interface_count]) |*i| {
        if (i.* == .sound) return &i.sound;
    }
    return null;
}

// null: the device has one already, or all are taken
fn freePort(side: *const [max]Port, controller: usize, slot: u8) ?usize {
    var free: ?usize = null;
    for (side, 0..) |*p, i| {
        if (p.slot == slot and p.controller == controller) return null;
        if (p.slot == 0 and free == null) free = i;
    }
    return free;
}

fn add(p: *Port, controller: usize, slot: u8, t: *const core.DeviceSlotTracker, spec: *const audio.Stream) void {
    p.controller = controller;
    p.slot = slot;
    p.attach_id = t.attach_id;
    p.spec = spec.*;
    const text = std.mem.sliceTo(&t.product, 0);
    const given = if (text.len > 0) text else "USB audio";
    @memset(&p.name, 0);
    @memcpy(p.name[0..@min(given.len, p.name.len - 1)], given[0..@min(given.len, p.name.len - 1)]);
    p.want_rate.store(0, .release);
    p.present.store(true, .release);
}

fn find(p: *const Port) ?*xhci.XhciDriver {
    const c = usb.controllerAt(p.controller) orelse return null;
    const t = &c.mgr.slots[p.slot];
    return if (t.port != 0 and t.attach_id == p.attach_id) c.drv else null;
}

fn lose(p: *Port) void {
    p.present.store(false, .release);
    p.takeWaiting();
    p.live = false;
    p.slot = 0;
    p.rate = 0;
    p.percent = 101;
    p.give();
}

// The device made to do what is asked; one that refuses is
// gone as far as sound goes
fn follow(p: *Port) void {
    const drv = find(p) orelse return;
    const want = p.want_rate.load(.acquire);
    if (want != p.rate) {
        p.takeWaiting();
        defer p.give();
        if (p.live) {
            drv.closeIso(&p.stream);
            if (p.spec.feedback != 0) drv.closeIso(&p.out.feedback);
            audio.select(drv, p.slot, &p.spec, false) catch {};
        }
        p.live = false;
        p.rate = want;
        p.out.flying = 0;
        if (want == 0) return;
        begin(p, drv, want) catch return p.present.store(false, .release);
        applyVolume(p, drv); // before the first sample
        p.live = true;
    } else if (want != 0) applyVolume(p, drv);
}

fn applyVolume(p: *Port, drv: *xhci.XhciDriver) void {
    const percent = p.want_percent.load(.acquire);
    if (percent == p.percent) return;
    p.percent = percent;
    const by_device = audio.setVolume(drv, p.slot, &p.spec, percent);
    // A microphone: 50 as it comes, 100 four times that. An
    // output: 100 as it comes.
    const unity: u32 = if (p.spec.endpoint & 0x80 != 0) 50 else 100;
    p.gain = if (by_device) 256 else @intCast(percent * percent * 256 / (unity * unity));
}

fn begin(p: *Port, drv: *xhci.XhciDriver, rate: u32) !void {
    if (p.trb_pages == null) p.trb_pages = memory.allocPages(xhci.IsoStream.pages, false);
    if (p.buffers == null) p.buffers = memory.allocPages(buffer_bytes / 4096, false);
    const out = p.spec.endpoint & 0x80 == 0;
    const speed = usb.controllerAt(p.controller).?.mgr.slots[p.slot].speed;
    const interval = xhci.endpointInterval(speed, 1, p.spec.interval);
    // A power of two, so no buffer crosses a page:
    const stride = try std.math.ceilPowerOfTwo(usize, p.spec.max_packet);
    // A microphone: 128 ms, or as many packets as fit
    const ms: usize = if (out) ahead_ms else 128;
    const wanted = @max(4, (ms * 8) >> @intCast(@min(interval, 6)));
    p.stream = .{
        .slot = p.slot,
        .dci = audio.dciOf(p.spec.endpoint),
        .trbs = @ptrCast(p.trb_pages orelse return error.OutOfMemory),
        .buffers = @intFromPtr(p.buffers orelse return error.OutOfMemory),
        .stride = stride,
        .packet = p.spec.max_packet,
        .packets = @min(wanted, buffer_bytes / stride, xhci.IsoStream.max_packets),
    };
    p.offset = 0;
    try audio.select(drv, p.slot, &p.spec, true);
    errdefer audio.select(drv, p.slot, &p.spec, false) catch {};
    audio.setRate(drv, p.slot, &p.spec, rate) catch |err| {
        // One that has a single rate may refuse to be told:
        if (p.spec.any_rate or p.spec.rate_count > 1) return err;
    };
    if (out) try beginOut(p, drv, rate, interval);
    errdefer if (out and p.spec.feedback != 0) drv.closeIso(&p.out.feedback);
    try drv.openIso(&p.stream, interval);
}

fn beginOut(p: *Port, drv: *xhci.XhciDriver, rate: u32, interval: u8) !void {
    const o = &p.out;
    o.seen = 0;
    o.part = 0;
    if (interval > 6) return error.Unsupported;
    o.interval = @intCast(interval);
    o.step = (@as(u64, rate) << 32 << o.interval) / 8000;
    if (p.spec.feedback == 0) return;
    if (p.spec.feedback_packet > feedback_stride) return error.Unsupported;
    if (o.feedback_pages == null) o.feedback_pages = memory.allocPages(xhci.IsoStream.pages + 1, false);
    const pages = o.feedback_pages orelse return error.OutOfMemory;
    o.feedback = .{
        .slot = p.slot,
        .dci = audio.dciOf(p.spec.feedback),
        .trbs = @ptrCast(pages),
        .buffers = @intFromPtr(pages) + xhci.IsoStream.pages * 4096,
        .stride = feedback_stride,
        .packet = p.spec.feedback_packet,
        .packets = feedback_packets,
    };
    try drv.openIso(&o.feedback, p.spec.feedback_period + 3);
}
