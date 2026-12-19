//! USB sound (Audio Class 1): what a configuration descriptor
//! says about microphones and outputs, and their requests.

const std = @import("std");
const xhci = @import("xhci.zig");

/// One direction of a device, its best setting
pub const Stream = struct {
    control_iface: u8 = 0,
    iface: u8 = 0,
    alt: u8 = 0,
    endpoint: u8 = 0,
    max_packet: u16 = 0,
    interval: u8 = 0,
    channels: u8 = 0,
    sample_bytes: u8 = 0,
    rates: [8]u32 = @splat(0),
    rate_count: u8 = 0,
    /// rates: the lowest and the highest, any between
    any_rate: bool = false,
    /// The endpoint takes a rate
    sets_rate: bool = false,
    /// An output with a clock of its own reports its pace here
    /// (0: none), every 2^feedback_period ms
    feedback: u8 = 0,
    feedback_packet: u16 = 0,
    feedback_period: u8 = 0,
    /// The feature unit (0: none), its channels with a mute and
    /// with a volume (bit 0: the master)
    feature: u8 = 0,
    mutes: u8 = 0,
    volumes: u8 = 0,

    pub fn can(s: *const Stream, rate: u32) bool {
        if (s.any_rate) return rate >= s.rates[0] and rate <= s.rates[1];
        return std.mem.indexOfScalar(u32, s.rates[0..s.rate_count], rate) != null;
    }

    fn score(s: *const Stream) u32 {
        const channels: u32 = if (s.channels > 2) 1 else s.channels;
        return @as(u32, @intFromBool(s.can(48000))) * 8 + @as(u32, @intFromBool(s.can(44100))) * 4 + channels;
    }

    fn usable(s: *const Stream) bool {
        const most: u8 = if (s.endpoint & 0x80 != 0) 2 else 8;
        return s.channels >= 1 and s.channels <= most and s.sample_bytes >= 2 and s.sample_bytes <= 4 and
            s.rate_count > 0 and s.max_packet > 0 and s.max_packet <= 1024; // one transaction an interval
    }
};

pub const Device = struct { in: ?Stream = null, out: ?Stream = null };

/// The index of an endpoint in the xHCI device context
pub fn dciOf(endpoint: u8) u8 {
    return (endpoint & 0x0F) * 2 + (endpoint >> 7);
}

const class_audio = 1;
const sub_control = 1;
const sub_streaming = 2;

/// The best microphone and the best output in a configuration:
/// PCM, 16 to 32 bits
pub fn parse(cfg: []const u8) Device {
    var found: Device = .{};
    var cur: Stream = .{};
    var control_iface: u8 = 0;
    var streaming = false;
    var pcm = false;
    var link: u8 = 0; // the terminal the interface streams
    var it: Descriptors = .{ .bytes = cfg };
    while (it.next()) |d| {
        switch (d[1]) {
            4 => if (d.len >= 9) { // interface
                if (streaming and pcm) keep(&found, cfg, link, &cur);
                streaming = false;
                // Class 1 has protocol 0 (class 2: 0x20):
                if (d[5] != class_audio or d[7] != 0) continue;
                if (d[6] == sub_control) control_iface = d[2];
                if (d[6] != sub_streaming) continue;
                streaming = true;
                pcm = false;
                cur = .{ .control_iface = control_iface, .iface = d[2], .alt = d[3] };
            },
            0x24 => if (streaming and d.len >= 7 and d[2] == 1) { // general
                link = d[3];
                pcm = d[5] == 1 and d[6] == 0;
            } else if (streaming and d.len >= 8 and d[2] == 2 and d[3] == 1) { // format
                cur.channels = d[4];
                cur.sample_bytes = d[5];
                cur.any_rate = d[7] == 0;
                const n: usize = if (cur.any_rate) 2 else @min(d[7], cur.rates.len);
                if (d.len < 8 + n * 3) continue;
                for (0..n) |i| cur.rates[i] = std.mem.readInt(u24, d[8 + i * 3 ..][0..3], .little);
                cur.rate_count = @intCast(n);
            },
            5 => if (streaming and d.len >= 7 and d[3] & 3 == 1) { // isochronous
                const packet = @as(u16, d[4]) | @as(u16, d[5]) << 8;
                if (cur.endpoint == 0) {
                    cur.endpoint = d[2];
                    cur.max_packet = packet;
                    cur.interval = d[6];
                } else if (cur.endpoint & 0x80 == 0 and d[2] & 0x80 != 0 and d[3] >> 4 & 3 != 2) {
                    cur.feedback = d[2];
                    cur.feedback_packet = packet;
                    cur.feedback_period = if (d.len >= 9 and d[7] <= 9) d[7] else 0;
                }
            },
            0x25 => if (streaming and d.len >= 4 and cur.endpoint != 0 and cur.feedback == 0) {
                cur.sets_rate = d[3] & 1 != 0;
            },
            else => {},
        }
    }
    if (streaming and pcm) keep(&found, cfg, link, &cur);
    return found;
}

// The setting read, if it is the best so far in its direction
fn keep(found: *Device, cfg: []const u8, link: u8, cur: *Stream) void {
    if (cur.endpoint == 0 or !cur.usable()) return;
    const in = cur.endpoint & 0x80 != 0;
    const best = if (in) &found.in else &found.out;
    if (best.*) |*b| if (cur.score() <= b.score()) return;
    if (in) findInputFeature(cfg, link, cur) else findOutputFeature(cfg, link, cur);
    best.* = cur.*;
}

const Descriptors = struct {
    bytes: []const u8,
    at: usize = 0,

    fn next(it: *Descriptors) ?[]const u8 {
        if (it.at + 2 > it.bytes.len) return null;
        const len = it.bytes[it.at];
        if (len < 2 or it.at + len > it.bytes.len) return null;
        defer it.at += len;
        return it.bytes[it.at..][0..len];
    }
};

// The feature unit the streaming terminal takes its sound from
fn findInputFeature(cfg: []const u8, terminal: u8, s: *Stream) void {
    const out = unit(cfg, terminal) orelse return;
    if (out[2] != 3 or out.len < 9) return; // an output terminal
    var id = out[7];
    for (0..4) |_| {
        const u = unit(cfg, id) orelse return;
        if (u[2] == 6) return takeFeature(u, s);
        id = sourceOf(u) orelse return;
    }
}

// The feature unit that gets its sound from the streaming
// terminal, directly or through a mixer or selector
fn findOutputFeature(cfg: []const u8, terminal: u8, s: *Stream) void {
    var id: u8 = 1;
    while (id < 255) : (id += 1) {
        const u = unit(cfg, id) orelse continue;
        if (u[2] != 6) continue;
        var from = u[4];
        for (0..4) |_| {
            if (from == terminal) return takeFeature(u, s);
            from = sourceOf(unit(cfg, from) orelse break) orelse break;
        }
    }
}

// A mixer or selector: its first source
fn sourceOf(u: []const u8) ?u8 {
    return if ((u[2] == 4 or u[2] == 5) and u.len > 5) u[5] else null;
}

// A feature unit: id, source, control map size, the maps
fn takeFeature(u: []const u8, s: *Stream) void {
    if (u.len < 7 or u[5] == 0) return;
    s.feature = u[3];
    var ch: usize = 0;
    while (6 + (ch + 1) * u[5] < u.len and ch <= 2) : (ch += 1) {
        const map = u[6 + ch * u[5]];
        if (map & 1 != 0) s.mutes |= @as(u8, 1) << @intCast(ch);
        if (map & 2 != 0) s.volumes |= @as(u8, 1) << @intCast(ch);
    }
}

// The terminal or unit with this ID in the control interface
fn unit(cfg: []const u8, id: u8) ?[]const u8 {
    var control = false;
    var it: Descriptors = .{ .bytes = cfg };
    while (it.next()) |d| {
        if (d[1] == 4 and d.len >= 9) control = d[5] == class_audio and d[6] == sub_control;
        if (control and d[1] == 0x24 and d.len >= 6 and d[2] >= 2 and d[3] == id) return d;
    }
    return null;
}

// REQUESTS (they wait)

const set_cur = 0x01;
const get_min = 0x82;
const get_max = 0x83;

pub fn select(drv: *xhci.XhciDriver, slot: u8, s: *const Stream, on: bool) !void {
    try drv.executeControlTransfer(slot, 0x01, 0x0B, if (on) s.alt else 0, s.iface, null, 0);
}

pub fn setRate(drv: *xhci.XhciDriver, slot: u8, s: *const Stream, rate: u32) !void {
    if (!s.sets_rate) return;
    var data: [4]u8 align(8) = undefined;
    std.mem.writeInt(u32, &data, rate, .little);
    try drv.executeControlTransfer(slot, 0x22, set_cur, 0x0100, s.endpoint, &data, 3);
}

/// 0-100 between the lowest and the highest level it has; false
/// without a volume control
pub fn setVolume(drv: *xhci.XhciDriver, slot: u8, s: *const Stream, percent: u32) bool {
    const index = @as(u16, s.feature) << 8 | s.control_iface;
    var done = false;
    for (0..3) |ch| {
        const channel: u16 = @intCast(ch);
        const b = @as(u8, 1) << @intCast(ch);
        var data: [2]u8 align(8) = .{ @intFromBool(percent == 0), 0 };
        if (s.mutes & b != 0) drv.executeControlTransfer(slot, 0x21, set_cur, 0x0100 | channel, index, &data, 1) catch {};
        if (s.volumes & b == 0) continue;
        const low = level(drv, slot, get_min, channel, index) orelse continue;
        const high = level(drv, slot, get_max, channel, index) orelse continue;
        if (high <= low) continue;
        const v = low + @divTrunc((high - low) * @as(i32, @intCast(percent)), 100);
        std.mem.writeInt(i16, &data, @intCast(v), .little);
        drv.executeControlTransfer(slot, 0x21, set_cur, 0x0200 | channel, index, &data, 2) catch continue;
        done = true;
    }
    return done;
}

fn level(drv: *xhci.XhciDriver, slot: u8, request: u8, channel: u16, index: u16) ?i32 {
    var data: [2]u8 align(8) = undefined;
    drv.executeControlTransfer(slot, 0xA1, request, 0x0200 | channel, index, &data, 2) catch return null;
    return std.mem.readInt(i16, &data, .little);
}
