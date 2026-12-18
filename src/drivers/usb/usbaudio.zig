//! USB microphones (Audio Class 1): what a configuration
//! descriptor says about them, and their requests.

const std = @import("std");
const xhci = @import("xhci.zig");

pub const Mic = struct {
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
    /// The feature unit (0: none), its channels with a mute and
    /// with a volume (bit 0: the master)
    feature: u8 = 0,
    mutes: u8 = 0,
    volumes: u8 = 0,

    pub fn can(m: *const Mic, rate: u32) bool {
        if (m.any_rate) return rate >= m.rates[0] and rate <= m.rates[1];
        return std.mem.indexOfScalar(u32, m.rates[0..m.rate_count], rate) != null;
    }

    pub fn dci(m: *const Mic) u8 {
        return (m.endpoint & 0x0F) * 2 + 1;
    }

    fn score(m: *const Mic) u32 {
        return @as(u32, @intFromBool(m.can(48000))) * 4 + @as(u32, @intFromBool(m.can(44100))) * 2 + m.channels;
    }
};

const class_audio = 1;
const sub_control = 1;
const sub_streaming = 2;

/// The best microphone in a configuration: PCM, 16 to 32 bits,
/// one or two channels
pub fn parse(cfg: []const u8) ?Mic {
    var best: ?Mic = null;
    var cur: Mic = .{};
    var control_iface: u8 = 0;
    var streaming = false;
    var pcm = false;
    var link: u8 = 0; // the terminal the interface streams
    var it: Descriptors = .{ .bytes = cfg };
    while (it.next()) |d| {
        switch (d[1]) {
            4 => if (d.len >= 9) { // interface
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
            5 => if (streaming and d.len >= 7 and d[2] & 0x80 != 0 and d[3] & 3 == 1) { // isochronous in
                cur.endpoint = d[2];
                cur.max_packet = @as(u16, d[4]) | @as(u16, d[5]) << 8;
                cur.interval = d[6];
            },
            0x25 => if (streaming and d.len >= 4 and cur.endpoint != 0) {
                cur.sets_rate = d[3] & 1 != 0;
                const fits = cur.channels >= 1 and cur.channels <= 2 and cur.sample_bytes >= 2 and cur.sample_bytes <= 4;
                // One transaction an interval is enough for these:
                if (!pcm or !fits or cur.rate_count == 0 or cur.max_packet == 0 or cur.max_packet > 1024) continue;
                findFeature(cfg, link, &cur);
                if (best == null or cur.score() > best.?.score()) best = cur;
            },
            else => {},
        }
    }
    return best;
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
fn findFeature(cfg: []const u8, terminal: u8, mic: *Mic) void {
    const out = unit(cfg, terminal) orelse return;
    if (out[2] != 3 or out.len < 9) return; // an output terminal
    var id = out[7];
    for (0..4) |_| {
        const u = unit(cfg, id) orelse return;
        switch (u[2]) {
            6 => { // feature: id, source, control map size, the maps
                if (u.len < 7 or u[5] == 0) return;
                mic.feature = u[3];
                var ch: usize = 0;
                while (6 + (ch + 1) * u[5] < u.len and ch <= 2) : (ch += 1) {
                    const map = u[6 + ch * u[5]];
                    if (map & 1 != 0) mic.mutes |= @as(u8, 1) << @intCast(ch);
                    if (map & 2 != 0) mic.volumes |= @as(u8, 1) << @intCast(ch);
                }
                return;
            },
            4, 5 => id = if (u.len > 5) u[5] else return, // mixer, selector: the first source
            else => return,
        }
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

pub fn select(drv: *xhci.XhciDriver, slot: u8, mic: *const Mic, on: bool) !void {
    try drv.executeControlTransfer(slot, 0x01, 0x0B, if (on) mic.alt else 0, mic.iface, null, 0);
}

pub fn setRate(drv: *xhci.XhciDriver, slot: u8, mic: *const Mic, rate: u32) !void {
    if (!mic.sets_rate) return;
    var data: [4]u8 align(8) = undefined;
    std.mem.writeInt(u32, &data, rate, .little);
    try drv.executeControlTransfer(slot, 0x22, set_cur, 0x0100, mic.endpoint, &data, 3);
}

/// 0-100 between the lowest and the highest level it has; false
/// without a volume control
pub fn setVolume(drv: *xhci.XhciDriver, slot: u8, mic: *const Mic, percent: u32) bool {
    const index = @as(u16, mic.feature) << 8 | mic.control_iface;
    var done = false;
    for (0..3) |ch| {
        const channel: u16 = @intCast(ch);
        const b = @as(u8, 1) << @intCast(ch);
        var data: [2]u8 align(8) = .{ @intFromBool(percent == 0), 0 };
        if (mic.mutes & b != 0) drv.executeControlTransfer(slot, 0x21, set_cur, 0x0100 | channel, index, &data, 1) catch {};
        if (mic.volumes & b == 0) continue;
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
