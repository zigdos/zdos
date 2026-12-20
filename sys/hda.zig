// HDA.SYS: High Definition Audio (any PCI class 04, subclass 03).
// 16-bit stereo on the first codec's output pins, each by a path to a DAC.
// One stream, a 64 KiB cyclic buffer whose played part is silenced
// again, so a pause in writing is quiet. No interrupts: ZDOS asks.
// Speakers off while headphones are plugged (SNDOUTPUT=).
// Records from a labeled microphone or line input.
const std = @import("std");
const builtin = @import("builtin");
const drv = @import("drv");

export const zdos_driver_ids = [_]drv.PciId{
    .{ .vendor = drv.any_vendor, .device = 0x0403 }, // multimedia, HD Audio
    .{ .vendor = 0, .device = 0 },
};

var api: *const drv.Api = undefined;
var regs: usize = 0;

// REGISTERS: explicit widths, a volatile struct field may be read
// narrower than the device wants

fn r8(off: usize) u8 {
    return @truncate(rd(off, 1));
}
fn r16(off: usize) u16 {
    return @truncate(rd(off, 2));
}
fn r32(off: usize) u32 {
    return rd(off, 4);
}

fn rd(off: usize, comptime size: u8) u32 {
    const a = regs + off;
    return switch (builtin.cpu.arch) {
        .x86_64, .x86 => switch (size) {
            1 => asm volatile ("movzbl (%[a]), %[r]"
                : [r] "=r" (-> u32),
                : [a] "r" (a),
                : "memory"
            ),
            2 => asm volatile ("movzwl (%[a]), %[r]"
                : [r] "=r" (-> u32),
                : [a] "r" (a),
                : "memory"
            ),
            else => asm volatile ("movl (%[a]), %[r]"
                : [r] "=r" (-> u32),
                : [a] "r" (a),
                : "memory"
            ),
        },
        .aarch64 => switch (size) {
            1 => asm volatile ("ldrb %[r:w], [%[a]]"
                : [r] "=r" (-> u32),
                : [a] "r" (a),
                : "memory"
            ),
            2 => asm volatile ("ldrh %[r:w], [%[a]]"
                : [r] "=r" (-> u32),
                : [a] "r" (a),
                : "memory"
            ),
            else => asm volatile ("ldr %[r:w], [%[a]]"
                : [r] "=r" (-> u32),
                : [a] "r" (a),
                : "memory"
            ),
        },
        .riscv64 => @truncate(switch (size) {
            1 => asm volatile ("lbu %[r], 0(%[a])\n fence i, ir"
                : [r] "=r" (-> u64),
                : [a] "r" (a),
                : "memory"
            ),
            2 => asm volatile ("lhu %[r], 0(%[a])\n fence i, ir"
                : [r] "=r" (-> u64),
                : [a] "r" (a),
                : "memory"
            ),
            else => asm volatile ("lwu %[r], 0(%[a])\n fence i, ir"
                : [r] "=r" (-> u64),
                : [a] "r" (a),
                : "memory"
            ),
        }),
        else => @compileError("HDA.SYS: x86, ARM64, and RISC-V only"),
    };
}

fn w8(off: usize, v: u8) void {
    wr(off, v, 1);
}
fn w16(off: usize, v: u16) void {
    wr(off, v, 2);
}
fn w32(off: usize, v: u32) void {
    wr(off, v, 4);
}

fn wr(off: usize, v: u32, comptime size: u8) void {
    const a = regs + off;
    switch (builtin.cpu.arch) {
        .x86_64, .x86 => switch (size) {
            1 => asm volatile ("movb %[v], (%[a])"
                :
                : [v] "q" (@as(u8, @truncate(v))),
                  [a] "r" (a),
                : "memory"
            ),
            2 => asm volatile ("movw %[v], (%[a])"
                :
                : [v] "r" (@as(u16, @truncate(v))),
                  [a] "r" (a),
                : "memory"
            ),
            else => asm volatile ("movl %[v], (%[a])"
                :
                : [v] "r" (v),
                  [a] "r" (a),
                : "memory"
            ),
        },
        .aarch64 => switch (size) {
            1 => asm volatile ("dsb sy\n strb %[v:w], [%[a]]"
                :
                : [v] "r" (v),
                  [a] "r" (a),
                : "memory"
            ),
            2 => asm volatile ("dsb sy\n strh %[v:w], [%[a]]"
                :
                : [v] "r" (v),
                  [a] "r" (a),
                : "memory"
            ),
            else => asm volatile ("dsb sy\n str %[v:w], [%[a]]"
                :
                : [v] "r" (v),
                  [a] "r" (a),
                : "memory"
            ),
        },
        .riscv64 => switch (size) {
            1 => asm volatile ("fence iorw, ow\n sb %[v], 0(%[a])"
                :
                : [v] "r" (@as(u64, v)),
                  [a] "r" (a),
                : "memory"
            ),
            2 => asm volatile ("fence iorw, ow\n sh %[v], 0(%[a])"
                :
                : [v] "r" (@as(u64, v)),
                  [a] "r" (a),
                : "memory"
            ),
            else => asm volatile ("fence iorw, ow\n sw %[v], 0(%[a])"
                :
                : [v] "r" (@as(u64, v)),
                  [a] "r" (a),
                : "memory"
            ),
        },
        else => @compileError("HDA.SYS: x86, ARM64, and RISC-V only"),
    }
}

const GCAP = 0x00;
const GCTL = 0x08;
const STATESTS = 0x0E;
const INTCTL = 0x20;
const CORBLBASE = 0x40;
const CORBUBASE = 0x44;
const CORBWP = 0x48;
const CORBRP = 0x4A;
const CORBCTL = 0x4C;
const CORBSIZE = 0x4E;
const RIRBLBASE = 0x50;
const RIRBUBASE = 0x54;
const RIRBWP = 0x58;
const RINTCNT = 0x5A;
const RIRBCTL = 0x5C;
const RIRBSTS = 0x5D;
const RIRBSIZE = 0x5E;

// Stream descriptor registers, from its base:
const SD_CTL = 0x00; // 3 bytes: SRST bit 0, RUN bit 1, stream number 23:20
const SD_STS = 0x03;
const SD_LPIB = 0x04;
const SD_CBL = 0x08;
const SD_LVI = 0x0C;
const SD_FIFOS = 0x10;
const SD_FMT = 0x12;
const SD_BDPL = 0x18;
const SD_BDPU = 0x1C;

// False on timeout.
fn waitFor(ms: u64, comptime cond: fn () bool) bool {
    const until = api.millis() + ms;
    while (!cond()) {
        if (api.millis() > until) return false;
        api.delay_us(10);
    }
    return true;
}

// A register bit seen set (or clear) within 10 ms.
fn waitBit(off: usize, bit: u8, set: bool) void {
    const until = api.millis() + 10;
    while ((r8(off) & bit != 0) != set and api.millis() <= until) api.delay_us(10);
}

fn physLow(p: usize) u32 {
    return @truncate(p);
}
fn physHigh(p: usize) u32 {
    return @truncate(@as(u64, p) >> 32);
}

// CONTROLLER AND COMMANDS

var corb: [*]volatile u32 = undefined;
var rirb: [*]volatile u64 = undefined;
var corb_entries: u16 = 0;
var rirb_entries: u16 = 0;
var rirb_read: u16 = 0;

fn reset() bool {
    w8(CORBCTL, 0);
    w8(RIRBCTL, 0);
    w32(GCTL, r32(GCTL) & ~@as(u32, 1));
    if (!waitFor(100, struct {
        fn f() bool {
            return r32(GCTL) & 1 == 0;
        }
    }.f)) return false;
    api.delay_us(100);
    w32(GCTL, r32(GCTL) | 1);
    if (!waitFor(100, struct {
        fn f() bool {
            return r32(GCTL) & 1 != 0;
        }
    }.f)) return false;
    api.delay_us(1000); // codecs announce themselves (STATESTS) within 521 us
    w32(INTCTL, 0); // polled
    return true;
}

// The size code and entries.
fn ringSize(reg: usize) struct { code: u8, entries: u16 } {
    const caps = r8(reg) >> 4;
    if (caps & 4 != 0) return .{ .code = 2, .entries = 256 };
    if (caps & 2 != 0) return .{ .code = 1, .entries = 16 };
    return .{ .code = 0, .entries = 2 };
}

fn setupRings() bool {
    const page = api.alloc_pages(1) orelse return false;
    const p = @intFromPtr(page);
    corb = @ptrCast(@alignCast(page));
    rirb = @ptrFromInt(p + 2048);

    const cs = ringSize(CORBSIZE);
    corb_entries = cs.entries;
    w8(CORBSIZE, (r8(CORBSIZE) & 0xFC) | cs.code);
    w32(CORBLBASE, physLow(p));
    w32(CORBUBASE, physHigh(p));
    // Read pointer reset: bit 15 set, seen, cleared (some controllers
    // never show it: then go on):
    w16(CORBRP, 0x8000);
    _ = waitFor(5, struct {
        fn f() bool {
            return r16(CORBRP) & 0x8000 != 0;
        }
    }.f);
    w16(CORBRP, 0);
    _ = waitFor(5, struct {
        fn f() bool {
            return r16(CORBRP) & 0x8000 == 0;
        }
    }.f);
    w16(CORBWP, 0);
    w8(CORBCTL, 0x02); // DMA on

    const rs = ringSize(RIRBSIZE);
    rirb_entries = rs.entries;
    w8(RIRBSIZE, (r8(RIRBSIZE) & 0xFC) | rs.code);
    w32(RIRBLBASE, physLow(p + 2048));
    w32(RIRBUBASE, physHigh(p + 2048));
    w16(RIRBWP, 0x8000); // write pointer reset
    // At this response count controllers (QEMU's) stop taking commands
    // until RIRBSTS is cleared, which command does. INTCTL stays off:
    w16(RINTCNT, 0xFF);
    w8(RIRBSTS, 0x05);
    w8(RIRBCTL, 0x03); // DMA on, response count flag on
    rirb_read = 0;
    return true;
}

var command_failed = false;

// Verbs above 0xF take an 8-bit payload, the 4-bit ones 16 bits.
fn send(cad: u32, nid: u32, verb: u32, payload: u32) void {
    const body: u32 = if (verb > 0xF) (verb << 8) | (payload & 0xFF) else (verb << 16) | (payload & 0xFFFF);
    const wp = (r16(CORBWP) + 1) % corb_entries;
    corb[wp] = (cad << 28) | (nid << 20) | body;
    w16(CORBWP, wp);
}

// The next solicited answer, if one has come.
fn nextAnswer() ?u32 {
    while (r16(RIRBWP) % rirb_entries != rirb_read) {
        rirb_read = (rirb_read + 1) % rirb_entries;
        const e = rirb[rirb_read];
        w8(RIRBSTS, 0x05); // responses taken: the controller goes on
        if ((e >> 32) & 0x10 == 0) return @truncate(e);
    }
    return null;
}

// The answer is 0 after a timeout. Answers to posted commands
// come first, in order: those go to takePosted.
fn command(cad: u32, nid: u32, verb: u32, payload: u32) u32 {
    send(cad, nid, verb, payload);
    const until = api.millis() + 20;
    while (true) {
        if (nextAnswer()) |a| {
            if (taken < posted) {
                takePosted(a);
                continue;
            }
            return a;
        }
        if (api.millis() > until) {
            command_failed = true;
            return 0;
        }
        api.delay_us(5);
    }
}

fn param(cad: u32, nid: u32, id: u32) u32 {
    return command(cad, nid, 0xF00, id);
}

// THE CODEC'S WIDGETS: OUTPUT PINS TO CONVERTERS

const max_nodes = 128;
const max_depth = 6;
const Node = struct {
    caps: u32 = 0, // audio widget capabilities
    conns: [16]u8 = undefined,
    conn_count: u8 = 0,
};

var codec: u32 = 0;
var afg: u32 = 0;
var nodes = [_]Node{.{}} ** max_nodes;
var first_node: u32 = 0;
var node_count: u32 = 0;

fn kind(nid: u32) u32 {
    return (nodes[nid].caps >> 20) & 0xF;
}

const kind_output = 0;
const kind_input = 1;
const kind_mixer = 2;
const kind_selector = 3;
const kind_pin = 4;

// Short form 4 entries, long form 2 per answer; an entry with the range
// bit stands for all nodes from the previous one.
fn readConnections(nid: u32) void {
    const len_info = param(codec, nid, 0x0E);
    const long = len_info & 0x80 != 0;
    const len = len_info & 0x7F;
    const per: u32 = if (long) 2 else 4;
    const bits: u5 = if (long) 16 else 8;
    var n = &nodes[nid];
    n.conn_count = 0;
    var prev: u32 = 0;
    var i: u32 = 0;
    while (i < len) : (i += per) {
        const r = command(codec, nid, 0xF02, i);
        for (0..per) |k| {
            if (i + k >= len) break;
            const raw = (r >> @intCast(k * bits)) & ((@as(u32, 1) << bits) - 1);
            const range = raw & (@as(u32, 1) << (bits - 1)) != 0;
            const id = raw & ((@as(u32, 1) << (bits - 1)) - 1);
            if (range and prev != 0) {
                var x = prev + 1;
                while (x <= id) : (x += 1) addConn(n, x);
            } else addConn(n, id);
            prev = id;
        }
    }
}

fn addConn(n: *Node, id: u32) void {
    if (n.conn_count < n.conns.len and id < max_nodes) {
        n.conns[n.conn_count] = @intCast(id);
        n.conn_count += 1;
    }
}

// Its nodes, and at each the index of the connection taken:
var path: [max_depth]u8 = undefined;
var path_index: [max_depth]u8 = undefined;
var path_len: usize = 0;

fn findPath(nid: u32, depth: usize) bool {
    if (depth == max_depth or nid < first_node or nid >= first_node + node_count) return false;
    path[depth] = @intCast(nid);
    if (kind(nid) == kind_output) {
        path_len = depth + 1;
        return true;
    }
    if (depth > 0 and kind(nid) != kind_mixer and kind(nid) != kind_selector) return false;
    const n = &nodes[nid];
    for (n.conns[0..n.conn_count], 0..) |c, i| {
        path_index[depth] = @intCast(i);
        if (findPath(c, depth + 1)) return true;
    }
    return false;
}

// The widget's own, else the function group's.
fn ampCaps(nid: u32, output: bool) u32 {
    const id: u32 = if (output) 0x12 else 0x0D;
    const own = nodes[nid].caps & (1 << 3) != 0; // amp parameter override
    return param(codec, if (own) nid else afg, id);
}

// Output or input (index), both channels, gain, mute.
fn setAmp(nid: u32, output: bool, index: u32, gain: u32, mute: bool) void {
    const payload: u32 = (if (output) @as(u32, 1) << 15 else @as(u32, 1) << 14) | (3 << 12) | (index << 8) |
        (if (mute) @as(u32, 0x80) else 0) | (gain & 0x7F);
    _ = command(codec, nid, 0x3, payload);
}

// The converters playing, and the output amps the volume sets:
var dacs: [8]u8 = undefined;
var dac_count: usize = 0;
const Volume = struct { nid: u8, steps: u8 };
var volumes: [8]Volume = undefined;
var volume_count: usize = 0;

fn addDac(nid: u32) void {
    for (dacs[0..dac_count]) |d| if (d == nid) return;
    if (dac_count < dacs.len) {
        dacs[dac_count] = @intCast(nid);
        dac_count += 1;
    }
}

fn addVolume(nid: u32, steps: u32) void {
    for (volumes[0..volume_count]) |v| if (v.nid == nid) return;
    if (volume_count < volumes.len) {
        volumes[volume_count] = .{ .nid = @intCast(nid), .steps = @intCast(steps) };
        volume_count += 1;
    }
}

// Connections chosen, amps on at 0 dB, the pin driving.
fn setupPath(device: u32, pin_caps: u32) u8 {
    for (path[0..path_len], 0..) |nid, i| {
        _ = command(codec, nid, 0x705, 0); // power D0
        const caps = nodes[nid].caps;
        const k = kind(nid);
        if (i + 1 < path_len) {
            if (k == kind_mixer) {
                if (caps & (1 << 1) != 0) { // input amp
                    const ac = ampCaps(nid, false);
                    setAmp(nid, false, path_index[i], ac & 0x7F, false);
                }
            } else if (nodes[nid].conn_count > 1) {
                _ = command(codec, nid, 0x701, path_index[i]); // connection select
            }
        }
        if (caps & (1 << 2) != 0) { // output amp
            const ac = ampCaps(nid, true);
            const steps = (ac >> 8) & 0x7F;
            setAmp(nid, true, 0, ac & 0x7F, false);
            if (steps > 0 and k != kind_pin) addVolume(nid, steps);
        }
    }
    const pin = path[0];
    // Output on; headphone drive where it is headphones:
    const ctl: u8 = if (device == 2 and pin_caps & (1 << 3) != 0) 0xC0 else 0x40;
    _ = command(codec, pin, 0x707, ctl);
    if (pin_caps & (1 << 16) != 0) _ = command(codec, pin, 0x70C, 0x02); // EAPD on
    addDac(path[path_len - 1]);
    return ctl;
}

var labeled = false; // the codec has line out, speakers, or headphones
var settled = false; // such a codec is in use

fn setupCodec() bool {
    jack_count = 0;
    speaker_count = 0;
    phone_count = 0;
    const root = param(codec, 0, 0x04);
    const fg_start = (root >> 16) & 0xFF;
    const fg_count = root & 0xFF;
    afg = 0;
    for (0..fg_count) |i| {
        const nid: u32 = fg_start + @as(u32, @intCast(i));
        if (param(codec, nid, 0x05) & 0xFF == 1) {
            afg = nid;
            break;
        }
    }
    if (afg == 0) return false;
    _ = command(codec, afg, 0x705, 0); // power D0
    api.delay_us(10_000);
    const sub = param(codec, afg, 0x04);
    first_node = (sub >> 16) & 0xFF;
    if (first_node == 0 or first_node >= max_nodes) return false;
    node_count = @min(sub & 0xFF, max_nodes - first_node);
    for (first_node..first_node + node_count) |nid| {
        nodes[nid].caps = param(codec, @intCast(nid), 0x09);
        if (nodes[nid].caps & (1 << 8) != 0) readConnections(@intCast(nid)) else nodes[nid].conn_count = 0;
    }
    // Connected line out, speaker, headphones; failing those,
    // any pin that can output:
    var found = false;
    for (0..2) |pass| {
        for (first_node..first_node + node_count) |nid| {
            if (kind(@intCast(nid)) != kind_pin) continue;
            const pin_caps = param(codec, @intCast(nid), 0x0C);
            if (pin_caps & (1 << 4) == 0) continue; // not output capable
            const config = command(codec, @intCast(nid), 0xF1C, 0);
            const device = (config >> 20) & 0xF;
            const connected = config >> 30 != 1;
            if (pass == 0 and !(connected and device <= 2)) continue;
            if (!findPath(@intCast(nid), 0)) continue;
            labeled = pass == 0;
            const ctl = setupPath(device, pin_caps);
            addPin(@intCast(nid), device, config, pin_caps, ctl);
            found = true;
        }
        if (found) break;
    }
    // Posted commands must fit in the rings:
    if (speaker_count == 0 or corb_entries < 16 or rirb_entries < 16) jack_count = 0;
    speakers_on = true;
    phones_on = true;
    plugged = false;
    findInputs();
    return found and !command_failed;
}

// HEADPHONES
// Jacks are asked without waiting; the answers are taken
// the next time.

const max_jacks = 4;
const check_ms = 200;
const max_misses = 3;

const Jack = struct { nid: u8, trigger: bool };
const Pin = struct { nid: u8, ctl: u8, eapd: bool };
var jacks: [max_jacks]Jack = undefined;
var jack_count: usize = 0;
var speakers: [8]Pin = undefined;
var speaker_count: usize = 0;
var phones: [4]Pin = undefined;
var phone_count: usize = 0;
var speakers_on = true;
var phones_on = true;
var jacks_off = false; // the codec doesn't answer: as unplugged
var plugged = false;
var last_sense = false;
var next_check: u64 = 0;
var misses: u32 = 0;

// The round: commands posted, answers taken, jack ones marked
var expect: [max_jacks * 2]bool = undefined;
var posted: usize = 0;
var taken: usize = 0;
var round_plugged = false;

// Headphone EAPD stays on: on some codecs it drives the speakers.
fn addPin(nid: u8, device: u32, config: u32, pin_caps: u32, ctl: u8) void {
    if (device == 1 and speaker_count < speakers.len) {
        speakers[speaker_count] = .{ .nid = nid, .ctl = ctl, .eapd = pin_caps & (1 << 16) != 0 };
        speaker_count += 1;
    }
    if (device != 2) return;
    if (phone_count < phones.len) {
        phones[phone_count] = .{ .nid = nid, .ctl = ctl, .eapd = false };
        phone_count += 1;
    }
    const jack = config >> 30 == 0;
    const senses = pin_caps & (1 << 2) != 0 and (config >> 8) & 1 == 0;
    if (jack and senses and jack_count < max_jacks) {
        jacks[jack_count] = .{ .nid = nid, .trigger = pin_caps & (1 << 1) != 0 };
        jack_count += 1;
    }
}

fn outputMode() u32 {
    if (api.slots * @sizeOf(usize) < @offsetOf(drv.Api, "sound_output")) return drv.sound_output.auto;
    return api.sound_output();
}

fn setPins(pins: []const Pin, on: bool) void {
    for (pins) |p| {
        _ = command(codec, p.nid, 0x707, if (on) p.ctl else 0);
        if (p.eapd) _ = command(codec, p.nid, 0x70C, if (on) 0x02 else 0);
    }
}

// Never both off: a mode without its pins plays on the others.
fn route() void {
    const mode = outputMode();
    var sp = switch (mode) {
        drv.sound_output.both, drv.sound_output.speakers => true,
        drv.sound_output.headphones => false,
        else => !plugged,
    };
    var ph = mode != drv.sound_output.speakers;
    if (!sp and phone_count == 0) sp = true;
    if (!ph and speaker_count == 0) ph = true;
    if (sp != speakers_on) {
        speakers_on = sp;
        setPins(speakers[0..speaker_count], sp);
    }
    if (ph != phones_on) {
        phones_on = ph;
        setPins(phones[0..phone_count], ph);
    }
}

fn sensing() bool {
    return jack_count > 0 and !jacks_off and outputMode() == drv.sound_output.auto;
}

fn post(nid: u8, verb: u32, is_sense: bool) void {
    send(codec, nid, verb, 0);
    expect[posted] = is_sense;
    posted += 1;
}

fn takePosted(answer: u32) void {
    if (expect[taken] and answer & (1 << 31) != 0) round_plugged = true;
    taken += 1;
}

// At start: asked and waited for.
fn senseNow() void {
    next_check = api.millis() + check_ms;
    if (sensing()) {
        var any = false;
        for (jacks[0..jack_count]) |j| {
            if (j.trigger) _ = command(codec, j.nid, 0x709, 0);
            if (command(codec, j.nid, 0xF09, 0) & (1 << 31) != 0) any = true;
        }
        last_sense = any;
        plugged = any;
    }
    route();
}

// While playing: a plug change counts when two rounds agree.
fn checkJacks() void {
    while (taken < posted) takePosted(nextAnswer() orelse break);
    const now = api.millis();
    if (now < next_check) return;
    next_check = now + check_ms;
    defer route();
    if (taken < posted) {
        misses += 1;
        if (misses < max_misses) return;
        taken = posted; // lost: the next answers are command's
        jacks_off = true;
        plugged = false;
        return;
    }
    if (!sensing()) return;
    if (posted > 0) {
        misses = 0;
        if (round_plugged == last_sense) plugged = round_plugged;
        last_sense = round_plugged;
    }
    posted = 0;
    taken = 0;
    round_plugged = false;
    for (jacks[0..jack_count]) |j| {
        if (j.trigger) post(j.nid, 0x709, false);
        post(j.nid, 0xF09, true);
    }
}

// THE STREAM

const buffer_size = 64 * 1024;
const parts = 4;
const stream_tag = 1;
const margin = 1024; // bytes ahead of the DMA position new samples start

var sd: usize = 0; // the output stream's registers
var buffer: [*]u8 = undefined;
var running = false;
var last_pos: u32 = 0;
var written: u64 = 0;
var played: u64 = 0;

fn setupStream() bool {
    const gcap = r16(GCAP);
    const inputs = (gcap >> 8) & 0xF;
    const outputs = (gcap >> 12) & 0xF;
    if (outputs == 0) return false;
    sd = 0x80 + @as(usize, inputs) * 0x20;
    input_sd = if (inputs > 0) 0x80 else 0;
    buffer = allocBuffer() orelse return false;
    return true;
}

// The buffer, then its parts list.
fn allocBuffer() ?[*]u8 {
    const pages = api.alloc_pages(buffer_size / 4096 + 1) orelse return null;
    const bdl: [*]volatile u32 = @ptrCast(@alignCast(pages + buffer_size));
    const base = @intFromPtr(pages);
    for (0..parts) |i| {
        const at = base + i * (buffer_size / parts);
        bdl[i * 4 + 0] = physLow(at);
        bdl[i * 4 + 1] = physHigh(at);
        bdl[i * 4 + 2] = buffer_size / parts;
        bdl[i * 4 + 3] = 0; // no interrupt
    }
    return pages;
}

// Base 48 or 44.1 kHz, multiplier, divisor; the converters'
// rate bit (parameter 0x0A).
const Rate = struct { hz: u32, base: u32, mult: u32, div: u32, bit: u5 };
const rates = [_]Rate{
    .{ .hz = 48000, .base = 0, .mult = 0, .div = 0, .bit = 6 },
    .{ .hz = 44100, .base = 1, .mult = 0, .div = 0, .bit = 5 },
    .{ .hz = 96000, .base = 0, .mult = 1, .div = 0, .bit = 8 },
    .{ .hz = 88200, .base = 1, .mult = 1, .div = 0, .bit = 7 },
    .{ .hz = 192000, .base = 0, .mult = 3, .div = 0, .bit = 10 },
    .{ .hz = 176400, .base = 1, .mult = 3, .div = 0, .bit = 9 },
    .{ .hz = 32000, .base = 0, .mult = 1, .div = 2, .bit = 4 },
    .{ .hz = 22050, .base = 1, .mult = 0, .div = 1, .bit = 3 },
    .{ .hz = 16000, .base = 0, .mult = 0, .div = 2, .bit = 2 },
    .{ .hz = 11025, .base = 1, .mult = 0, .div = 3, .bit = 1 },
    .{ .hz = 8000, .base = 0, .mult = 0, .div = 5, .bit = 0 },
};

fn supported(r: Rate) bool {
    for (dacs[0..dac_count]) |d| {
        if (!converts(d, r)) return false;
    }
    return true;
}

fn converts(nid: u32, r: Rate) bool {
    if (r.hz == 48000) return true;
    const own = nodes[nid].caps & (1 << 4) != 0; // format override
    const pcm = param(codec, if (own) nid else afg, 0x0A);
    return pcm & (@as(u32, 1) << r.bit) != 0;
}

fn rateOf(hz: u32) ?Rate {
    for (rates) |r| {
        if (r.hz == hz) return r;
    }
    return null;
}

// 16 bits, 2 channels.
fn formatOf(r: Rate) u16 {
    return @intCast((r.base << 14) | (r.mult << 11) | (r.div << 8) | (1 << 4) | 1);
}

fn haltStream(at: usize) void {
    w8(at + SD_CTL, r8(at + SD_CTL) & ~@as(u8, 0x02));
    waitBit(at + SD_CTL, 0x02, false);
}

// Reset, then ready to run over its buffer.
fn prepareStream(at: usize, buf: [*]u8, format: u16, tag: u8) void {
    w8(at + SD_CTL, r8(at + SD_CTL) | 0x01);
    waitBit(at + SD_CTL, 0x01, true);
    w8(at + SD_CTL, r8(at + SD_CTL) & ~@as(u8, 0x01));
    waitBit(at + SD_CTL, 0x01, false);
    @memset(buf[0..buffer_size], 0);
    const bdl = @intFromPtr(buf) + buffer_size;
    w32(at + SD_BDPL, physLow(bdl));
    w32(at + SD_BDPU, physHigh(bdl));
    w32(at + SD_CBL, buffer_size);
    w16(at + SD_LVI, parts - 1);
    w16(at + SD_FMT, format);
    w8(at + SD_CTL + 2, tag << 4);
    w8(at + SD_STS, 0x1C); // clear status
}

fn stopStream() void {
    haltStream(sd);
    running = false;
}

fn start(_: ?*anyopaque, hz: u32) callconv(drv.cc) bool {
    const r = rateOf(hz) orelse return false;
    if (!supported(r)) return false;
    if (running) stopStream();
    const format = formatOf(r);
    prepareStream(sd, buffer, format, stream_tag);
    for (dacs[0..dac_count]) |d| {
        _ = command(codec, d, 0x2, format);
        _ = command(codec, d, 0x706, stream_tag << 4);
    }
    last_pos = 0;
    written = 0;
    played = 0;
    senseNow();
    w8(sd + SD_CTL, r8(sd + SD_CTL) | 0x02); // run
    running = true;
    return true;
}

// What the DMA played is silenced again; the jacks checked.
fn update() void {
    if (!running) return;
    const pos = r32(sd + SD_LPIB) % buffer_size;
    const delta = (pos + buffer_size - last_pos) % buffer_size;
    if (pos >= last_pos) {
        @memset(buffer[last_pos..pos], 0);
    } else {
        @memset(buffer[last_pos..buffer_size], 0);
        @memset(buffer[0..pos], 0);
    }
    last_pos = pos;
    played += delta;
    checkJacks();
}

fn write(_: ?*anyopaque, data: [*]const u8, len: usize) callconv(drv.cc) usize {
    if (!running) return 0;
    update();
    if (written < played + margin) written = played + margin; // ran dry: ahead of the DMA
    const room = (buffer_size - margin) -| @as(usize, @intCast(written - played));
    const n = @min(len, room) & ~@as(usize, 3);
    var at: usize = @intCast(written % buffer_size);
    var left = n;
    var from: usize = 0;
    while (left > 0) {
        const part = @min(left, buffer_size - at);
        @memcpy(buffer[at..][0..part], data[from..][0..part]);
        from += part;
        left -= part;
        at = (at + part) % buffer_size;
    }
    written += n;
    return n;
}

fn queued(_: ?*anyopaque) callconv(drv.cc) usize {
    update();
    return if (written > played) @intCast(written - played) else 0;
}

fn stop(_: ?*anyopaque) callconv(drv.cc) void {
    if (running) stopStream();
    @memset(buffer[0..buffer_size], 0);
}

fn setVolume(_: ?*anyopaque, percent: u32) callconv(drv.cc) void {
    for (volumes[0..volume_count]) |v| {
        const gain = @as(u32, v.steps) * @min(percent, 100) / 100;
        setAmp(v.nid, true, 0, gain, percent == 0);
    }
}

var card: drv.SoundCard = .{
    .name_len = 0,
    .name = @splat(0),
    .start = start,
    .write = write,
    .queued = queued,
    .stop = stop,
    .set_volume = setVolume,
};

// RECORDING

const input_tag = 2;
const Input = struct {
    pin: u8,
    ctl: u8, // in, with microphone bias
    boost: ?u8, // the pin amp
    senses: bool,
    trigger: bool,
    // From the converter to the pin, the connection taken at each:
    path: [max_depth]u8,
    index: [max_depth]u8,
    len: usize,
};
var found_inputs: [4]?Input = @splat(null); // by sound_input value
var input_sd: usize = 0; // the stream registers (0: none)
var input_buffer: ?[*]u8 = null;
var recording: ?*const Input = null;
var input_last: u32 = 0;
var recorded: u64 = 0;
var input_read: u64 = 0;
var input_lag: u32 = 0; // bytes the controller may still hold

// The first pin a converter reaches, per kind.
fn findInputs() void {
    found_inputs = @splat(null);
    for (first_node..first_node + node_count) |n| {
        const nid: u8 = @intCast(n);
        if (kind(nid) != kind_pin) continue;
        const pin_caps = param(codec, nid, 0x0C);
        if (pin_caps & (1 << 5) == 0) continue; // not input capable
        const config = command(codec, nid, 0xF1C, 0);
        const port = config >> 30;
        if (port == 1) continue; // nothing connected
        const mic = (config >> 20) & 0xF == 0xA;
        if (!mic and (config >> 20) & 0xF != 0x8) continue;
        const which = if (!mic) drv.sound_input.line else if (port == 2) drv.sound_input.builtin else drv.sound_input.headset;
        if (found_inputs[which] != null or !reachInput(nid)) continue;
        found_inputs[which] = .{
            .pin = nid,
            .ctl = 0x20 | (if (mic) bias(pin_caps) else 0),
            .boost = if (mic) micBoost(nid) else null,
            .senses = port != 2 and pin_caps & (1 << 2) != 0 and (config >> 8) & 1 == 0,
            .trigger = pin_caps & (1 << 1) != 0,
            .path = path,
            .index = path_index,
            .len = path_len,
        };
        // Without bias a headset put in later isn't sensed:
        const in = &found_inputs[which].?;
        if (in.senses and labeled) powerPin(in);
    }
}

fn powerPin(in: *const Input) void {
    _ = command(codec, in.pin, 0x705, 0); // D0
    _ = command(codec, in.pin, 0x707, in.ctl);
}

// Supply share 80%, 50%, or 100%, as the pin can.
fn bias(pin_caps: u32) u8 {
    if (pin_caps & (1 << 12) != 0) return 4;
    if (pin_caps & (1 << 9) != 0) return 1;
    if (pin_caps & (1 << 13) != 0) return 5;
    return 0;
}

// Up to 20 dB; amp steps count in 0.25 dB.
fn micBoost(pin: u32) ?u8 {
    if (nodes[pin].caps & (1 << 1) == 0) return null;
    const ac = ampCaps(pin, false);
    const steps = (ac >> 8) & 0x7F;
    return @as(u8, @intCast(@min((ac & 0x7F) + 80 / (((ac >> 16) & 0x7F) + 1), steps)));
}

fn reachInput(pin: u32) bool {
    for (first_node..first_node + node_count) |n| {
        const digital = nodes[n].caps & (1 << 9) != 0;
        if (kind(@intCast(n)) == kind_input and !digital and findInputPath(@intCast(n), pin, 0)) return true;
    }
    return false;
}

fn findInputPath(nid: u32, pin: u32, depth: usize) bool {
    if (depth == max_depth or nid < first_node or nid >= first_node + node_count) return false;
    path[depth] = @intCast(nid);
    if (nid == pin) {
        path_len = depth + 1;
        return true;
    }
    if (depth > 0 and kind(nid) != kind_mixer and kind(nid) != kind_selector) return false;
    const n = &nodes[nid];
    for (n.conns[0..n.conn_count], 0..) |c, i| {
        path_index[depth] = @intCast(i);
        if (findInputPath(c, pin, depth + 1)) return true;
    }
    return false;
}

fn inputPlugged(_: ?*anyopaque, which: u32) callconv(drv.cc) bool {
    const in = found_inputs[which] orelse return false;
    if (!in.senses) return true;
    if (in.trigger) _ = command(codec, in.pin, 0x709, 0);
    return command(codec, in.pin, 0xF09, 0) & (1 << 31) != 0;
}

// Connections chosen, other mixer inputs muted, the pin on.
fn openInput(in: *const Input) void {
    for (in.path[0 .. in.len - 1], in.index[0 .. in.len - 1]) |nid, index| {
        _ = command(codec, nid, 0x705, 0); // power D0
        const caps = nodes[nid].caps;
        if (kind(nid) == kind_mixer) {
            if (caps & (1 << 1) != 0) {
                const unity = ampCaps(nid, false) & 0x7F;
                for (0..nodes[nid].conn_count) |i| setAmp(nid, false, @intCast(i), unity, i != index);
            }
        } else {
            if (nodes[nid].conn_count > 1) _ = command(codec, nid, 0x701, index);
            if (caps & (1 << 1) != 0) setAmp(nid, false, index, ampCaps(nid, false) & 0x7F, false);
        }
        if (caps & (1 << 2) != 0) setAmp(nid, true, 0, ampCaps(nid, true) & 0x7F, false);
    }
    powerPin(in);
    if (in.boost) |b| setAmp(in.pin, false, 0, b, false);
}

fn startInput(_: ?*anyopaque, which: u32, hz: u32) callconv(drv.cc) bool {
    if (found_inputs[which] == null) return false;
    const in = &found_inputs[which].?;
    const r = rateOf(hz) orelse return false;
    const adc = in.path[0];
    if (!converts(adc, r)) return false;
    if (input_buffer == null) input_buffer = allocBuffer();
    const buf = input_buffer orelse return false;
    stopInput(null);
    openInput(in);
    const format = formatOf(r);
    prepareStream(input_sd, buf, format, input_tag);
    _ = command(codec, adc, 0x2, format);
    _ = command(codec, adc, 0x706, input_tag << 4);
    input_last = 0;
    recorded = 0;
    input_read = 0;
    input_lag = std.math.clamp(@as(u32, r16(input_sd + SD_FIFOS)) + 1, 512, 4096);
    w8(input_sd + SD_CTL, r8(input_sd + SD_CTL) | 0x02); // run
    recording = in;
    return true;
}

fn readInput(_: ?*anyopaque, to: [*]u8, len: usize) callconv(drv.cc) usize {
    const buf = input_buffer orelse return 0;
    if (recording == null) return 0;
    const pos = r32(input_sd + SD_LPIB) % buffer_size;
    recorded += (pos + buffer_size - input_last) % buffer_size;
    input_last = pos;
    const ready = (recorded -| input_lag) & ~@as(u64, 3);
    // Read too late, the oldest part is written over:
    input_read = @max(input_read, ready -| (buffer_size - 2 * 4096));
    const n: usize = @min(len & ~@as(usize, 3), @as(usize, @intCast(ready - input_read)));
    const at: usize = @intCast(input_read % buffer_size);
    const first = @min(n, buffer_size - at);
    @memcpy(to[0..first], buf[at..][0..first]);
    @memcpy(to[first..n], buf[0 .. n - first]);
    input_read += n;
    return n;
}

fn stopInput(_: ?*anyopaque) callconv(drv.cc) void {
    const in = recording orelse return;
    haltStream(input_sd);
    _ = command(codec, in.path[0], 0x706, 0);
    if (!in.senses) _ = command(codec, in.pin, 0x707, 0);
    recording = null;
}

// The first amp with steps from the converter on.
fn setInputVolume(_: ?*anyopaque, percent: u32) callconv(drv.cc) void {
    const in = recording orelse return;
    for (in.path[0 .. in.len - 1], in.index[0 .. in.len - 1]) |nid, index| {
        if (nodes[nid].caps & (1 << 1) == 0) continue;
        const steps = (ampCaps(nid, false) >> 8) & 0x7F;
        if (steps == 0) continue;
        return setAmp(nid, false, index, steps * @min(percent, 100) / 100, percent == 0);
    }
}

var card_input: drv.SoundInput = .{
    .inputs = 0,
    .name_len = 0,
    .name = @splat(0),
    .plugged = inputPlugged,
    .start = startInput,
    .read = readInput,
    .stop = stopInput,
    .set_volume = setInputVolume,
};

fn registerInput() bool {
    if (input_sd == 0 or api.slots * @sizeOf(usize) < @offsetOf(drv.Api, "register_sound_input")) return false;
    card_input.inputs = 0;
    for (&found_inputs, 0..) |*in, i| {
        if (in.* != null) card_input.inputs |= @as(u32, 1) << @intCast(i);
    }
    card_input.name = card.name;
    card_input.name_len = card.name_len;
    return card_input.inputs != 0 and api.register_sound_input(&card_input);
}

fn fail(why: []const u8) bool {
    var line: [96]u8 = undefined;
    const text = std.fmt.bufPrint(&line, "HDA: {s}\n", .{why}) catch return false;
    api.log(text.ptr, text.len);
    return false;
}

export fn zdos_driver_init(a: *const drv.Api, dev: *const drv.Device) callconv(drv.cc) bool {
    // One controller, rather the one with labeled outputs than HDMI:
    if (settled) return false;
    api = a;
    const bar = dev.bars[0];
    if (bar == 0 or bar & 1 != 0) return false; // memory registers only
    const phys = bar & ~@as(u64, 0xF);
    if (phys > std.math.maxInt(usize) or !api.map_device(phys, 0x4000)) return false;
    regs = @intCast(phys);
    api.pci_enable(dev);
    if (!reset()) return fail("the controller doesn't leave reset");
    if (!setupRings()) return fail("no memory for its command rings");
    const present = r16(STATESTS);
    w16(STATESTS, present);
    if (present & 0x7FFF == 0) return fail("no codec");
    // The first codec with an audio function group and an output path:
    var cad: u32 = 0;
    const ok = while (cad < 15) : (cad += 1) {
        if (present & (@as(u16, 1) << @intCast(cad)) == 0) continue;
        codec = cad;
        command_failed = false;
        dac_count = 0;
        volume_count = 0;
        if (setupCodec()) break true;
    } else false;
    if (!ok or !setupStream()) {
        w8(CORBCTL, 0);
        w8(RIRBCTL, 0);
        return fail(if (!ok) (if (command_failed) "the codec doesn't answer" else "no output pin with a path to a converter") else "no output stream or memory");
    }
    settled = labeled;
    var buf: [64]u8 = undefined;
    const name = std.fmt.bufPrint(&buf, "HD Audio {X:0>4}:{X:0>4}", .{ dev.vendor, dev.device }) catch "HD Audio";
    @memcpy(card.name[0..name.len], name);
    card.name_len = @intCast(name.len);
    var line: [96]u8 = undefined;
    const jack = if (jack_count > 0) ", headphones sensed" else "";
    const records = registerInput();
    const mic = if (records) ", records" else "";
    const text = std.fmt.bufPrint(&line, "HDA: codec {d}, {d} output path(s){s}{s}\n", .{ codec, dac_count, jack, mic }) catch "HDA\n";
    api.log(text.ptr, text.len);
    return api.register_sound(&card) or records;
}
