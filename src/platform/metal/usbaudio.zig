// USB microphones for kernel/usbmic.zig: up to max at once. The
// hot-plug task finds them and starts and stops their streams
// (service, which waits for the devices); start and stop only
// say what is wanted. read never waits: it takes the packets
// received and queues them again.
const std = @import("std");
const platform = @import("../../platform.zig");
const usb = @import("usb.zig");
const memory = @import("memory.zig");
const core = @import("../../drivers/usb/usbcore.zig");
const xhci = core.xhci;
const audio = core.audio;

pub const max = 2;

const Mic = struct {
    // Who it is, while it stays plugged in (slot 0: none)
    controller: usize = 0,
    slot: u8 = 0,
    attach_id: u32 = 0,
    spec: audio.Mic = .{},
    name: [32]u8 = @splat(0),
    present: std.atomic.Value(bool) = .init(false),
    // Asked by start, stop, and setVolume; what the device has
    want_rate: std.atomic.Value(u32) = .init(0), // 0: stopped
    want_percent: std.atomic.Value(u32) = .init(60),
    rate: u32 = 0,
    percent: u32 = 101,
    // A new recording: what the stream still holds is old
    fresh: std.atomic.Value(bool) = .init(false),
    // read works on the stream, or service does
    busy: std.atomic.Value(bool) = .init(false),
    live: bool = false,
    stream: xhci.IsoStream = .{},
    trb_pages: ?[*]align(4096) u8 = null,
    buffers: ?[*]align(4096) u8 = null,
    offset: usize = 0, // bytes read in the front packet
    gain: i32 = 256, // 24.8, for one without a volume control

    fn take(m: *Mic) bool {
        return m.busy.cmpxchgStrong(false, true, .acquire, .monotonic) == null;
    }

    fn give(m: *Mic) void {
        m.busy.store(false, .release);
    }

    // For service: read lets go within microseconds
    fn takeWaiting(m: *Mic) void {
        while (!m.take()) {
            if (platform.io.wait) |wait| _ = wait(&released, released.count, 1000) else std.atomic.spinLoopHint();
        }
    }
};

var released: platform.IoEvent = .{}; // never signaled: a short sleep
var mics = [_]Mic{.{}} ** max;

const buffer_bytes = 128 * 1024;

// FROM THE SOUND TASK AND SOUND CALLS (THE SOUND LOCK)

pub fn present(i: usize) bool {
    return mics[i].present.load(.acquire);
}

pub fn name(i: usize) []const u8 {
    return std.mem.sliceTo(&mics[i].name, 0);
}

pub fn start(i: usize, rate: u32) bool {
    const m = &mics[i];
    if (!present(i) or !m.spec.can(rate)) return false;
    m.fresh.store(true, .release);
    m.want_rate.store(rate, .release);
    usb.wakeHotplug();
    return true;
}

pub fn stop(i: usize) void {
    mics[i].want_rate.store(0, .release);
    usb.wakeHotplug();
}

pub fn setVolume(i: usize, percent: u32) void {
    mics[i].want_percent.store(percent, .release);
    usb.wakeHotplug();
}

// 16-bit stereo frames
pub fn read(i: usize, to: []u8) usize {
    const m = &mics[i];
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
    var queued = false;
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
        queued = true;
    }
    if (queued) if (usb.controllerAt(m.controller)) |c| c.drv.kickIso(&m.stream);
    return n;
}

// FROM THE HOT-PLUG TASK (THE STORAGE LOCK)

pub const News = struct { came: bool, index: usize };

// Devices that came and went, streams started and stopped as
// asked: the news, as many as fit
pub fn service(out: []News) usize {
    usb.enter();
    defer usb.leave();
    var n: usize = 0;
    for (&mics, 0..) |*m, i| {
        if (m.slot == 0) continue;
        if (find(m) == null) {
            lose(m);
            if (n < out.len) {
                out[n] = .{ .came = false, .index = i };
                n += 1;
            }
        } else follow(m);
    }
    var ci: usize = 0;
    while (usb.controllerAt(ci)) |c| : (ci += 1) {
        for (1..xhci.MaxSlots + 1) |s| {
            const t = &c.mgr.slots[s];
            if (t.port == 0 or known(ci, @intCast(s))) continue;
            const spec = specOf(t) orelse continue;
            const i = for (&mics, 0..) |*m, k| {
                if (m.slot == 0) break k;
            } else return n;
            const m = &mics[i];
            m.controller = ci;
            m.slot = @intCast(s);
            m.attach_id = t.attach_id;
            m.spec = spec.*;
            const text = std.mem.sliceTo(&t.product, 0);
            const given = if (text.len > 0) text else "USB audio";
            @memset(&m.name, 0);
            @memcpy(m.name[0..@min(given.len, m.name.len - 1)], given[0..@min(given.len, m.name.len - 1)]);
            m.want_rate.store(0, .release);
            m.present.store(true, .release);
            if (n < out.len) {
                out[n] = .{ .came = true, .index = i };
                n += 1;
            }
        }
    }
    return n;
}

fn specOf(t: *const core.DeviceSlotTracker) ?*const audio.Mic {
    for (t.interfaces[0..t.interface_count]) |*i| {
        if (i.* == .microphone) return &i.microphone;
    }
    return null;
}

fn known(controller: usize, slot: u8) bool {
    for (&mics) |*m| {
        if (m.slot == slot and m.controller == controller) return true;
    }
    return false;
}

fn find(m: *const Mic) ?*xhci.XhciDriver {
    const c = usb.controllerAt(m.controller) orelse return null;
    const t = &c.mgr.slots[m.slot];
    return if (t.port != 0 and t.attach_id == m.attach_id) c.drv else null;
}

fn lose(m: *Mic) void {
    m.present.store(false, .release);
    m.takeWaiting();
    m.live = false;
    m.slot = 0;
    m.rate = 0;
    m.percent = 101;
    m.give();
}

// The device made to do what is asked; one that refuses is
// gone as far as recording goes
fn follow(m: *Mic) void {
    const drv = find(m) orelse return;
    const want = m.want_rate.load(.acquire);
    if (want != m.rate) {
        m.takeWaiting();
        defer m.give();
        if (m.live) {
            drv.closeIso(&m.stream);
            audio.select(drv, m.slot, &m.spec, false) catch {};
        }
        m.live = false;
        m.rate = want;
        if (want == 0) return;
        begin(m, drv, want) catch return m.present.store(false, .release);
        m.live = true;
    }
    const percent = m.want_percent.load(.acquire);
    if (want == 0 or percent == m.percent) return;
    m.percent = percent;
    const by_device = audio.setVolume(drv, m.slot, &m.spec, percent);
    // 50: as it comes, 100: four times that
    m.gain = if (by_device) 256 else @intCast(percent * percent * 256 / 2500);
}

fn begin(m: *Mic, drv: *xhci.XhciDriver, rate: u32) !void {
    if (m.trb_pages == null) m.trb_pages = memory.allocPages(xhci.IsoStream.pages, false);
    if (m.buffers == null) m.buffers = memory.allocPages(buffer_bytes / 4096, false);
    const speed = usb.controllerAt(m.controller).?.mgr.slots[m.slot].speed;
    const interval = xhci.endpointInterval(speed, 1, m.spec.interval);
    // A power of two, so no buffer crosses a page:
    const stride = try std.math.ceilPowerOfTwo(usize, m.spec.max_packet);
    // 128 ms, or as many packets as fit:
    const wanted = @as(usize, 1024) >> @intCast(@min(interval, 6));
    m.stream = .{
        .slot = m.slot,
        .dci = m.spec.dci(),
        .trbs = @ptrCast(m.trb_pages orelse return error.OutOfMemory),
        .buffers = @intFromPtr(m.buffers orelse return error.OutOfMemory),
        .stride = stride,
        .packet = m.spec.max_packet,
        .packets = @min(wanted, buffer_bytes / stride, xhci.IsoStream.max_packets),
    };
    m.offset = 0;
    try audio.select(drv, m.slot, &m.spec, true);
    errdefer audio.select(drv, m.slot, &m.spec, false) catch {};
    audio.setRate(drv, m.slot, &m.spec, rate) catch |err| {
        // One that has a single rate may refuse to be told:
        if (m.spec.any_rate or m.spec.rate_count > 1) return err;
    };
    try drv.openIso(&m.stream, interval);
}
