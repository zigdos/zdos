// MCI: the sequencer, MIDI files (.mid, .rmi) played on MIDI.ZDL
// (midi.zig) by commands and command strings, times in ms. Other
// device types aren't here.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../winmm.zig");
const midi = @import("midi.zig");
const w = zdos.win32;
const cc = w.cc;
const a = zdos.allocator;
const UINT = w.UINT;
const HWND = w.HWND;
const K = core.K;

const MCIERR_INVALID_DEVICE_ID = 257;
const MCIERR_UNRECOGNIZED_KEYWORD = 259;
const MCIERR_UNRECOGNIZED_COMMAND = 261;
const MCIERR_HARDWARE = 262;
const MCIERR_INVALID_DEVICE_NAME = 263;
const MCIERR_OUT_OF_MEMORY = 264;
const MCIERR_DEVICE_OPEN = 265;
const MCIERR_CANNOT_LOAD_DRIVER = 266;
const MCIERR_MISSING_COMMAND_STRING = 267;
const MCIERR_PARAM_OVERFLOW = 268;
const MCIERR_BAD_INTEGER = 270;
const MCIERR_MISSING_PARAMETER = 273;
const MCIERR_UNSUPPORTED_FUNCTION = 274;
const MCIERR_FILE_NOT_FOUND = 275;
const MCIERR_CANNOT_USE_ALL = 279;
const MCIERR_EXTENSION_NOT_FOUND = 281;
const MCIERR_OUTOFRANGE = 282;
const MCIERR_DUPLICATE_ALIAS = 289;
const MCIERR_BAD_TIME_FORMAT = 293;
const MCIERR_NO_CLOSING_QUOTE = 294;
const MCIERR_INVALID_FILE = 296;
const MCIERR_NULL_PARAMETER_BLOCK = 297;
const MCIERR_FILENAME_REQUIRED = 304;

const MCI_OPEN = 0x803;
const MCI_CLOSE = 0x804;
const MCI_PLAY = 0x806;
const MCI_SEEK = 0x807;
const MCI_STOP = 0x808;
const MCI_PAUSE = 0x809;
const MCI_INFO = 0x80A;
const MCI_GETDEVCAPS = 0x80B;
const MCI_SET = 0x80D;
const MCI_SYSINFO = 0x810;
const MCI_STATUS = 0x814;
const MCI_CUE = 0x830;
const MCI_RESUME = 0x855;

const MCI_NOTIFY = 0x1;
const MCI_WAIT = 0x2;
const MCI_FROM = 0x4;
const MCI_TO = 0x8;
const MCI_OPEN_ELEMENT = 0x200;
const MCI_OPEN_ALIAS = 0x400;
const MCI_OPEN_ELEMENT_ID = 0x800;
const MCI_OPEN_TYPE_ID = 0x1000;
const MCI_OPEN_TYPE = 0x2000;
const MCI_SEEK_TO_START = 0x100;
const MCI_SEEK_TO_END = 0x200;
const MCI_STATUS_ITEM = 0x100;
const MCI_STATUS_START = 0x200;
const MCI_INFO_PRODUCT = 0x100;
const MCI_INFO_FILE = 0x200;
const MCI_GETDEVCAPS_ITEM = 0x100;
const MCI_SET_DOOR_OPEN = 0x100;
const MCI_SET_DOOR_CLOSED = 0x200;
const MCI_SET_TIME_FORMAT = 0x400;
const MCI_SET_AUDIO = 0x800;
const MCI_SET_ON = 0x2000;
const MCI_SET_OFF = 0x4000;
const MCI_SYSINFO_QUANTITY = 0x100;
const MCI_SYSINFO_OPEN = 0x200;
const MCI_SYSINFO_NAME = 0x400;

const MCI_STATUS_LENGTH = 1;
const MCI_STATUS_POSITION = 2;
const MCI_STATUS_NUMBER_OF_TRACKS = 3;
const MCI_STATUS_MODE = 4;
const MCI_STATUS_MEDIA_PRESENT = 5;
const MCI_STATUS_TIME_FORMAT = 6;
const MCI_STATUS_READY = 7;
const MCI_STATUS_CURRENT_TRACK = 8;
const MCI_SEQ_STATUS_PORT = 0x4003;
const MCI_SEQ_MAPPER = 65535;
const MCI_MODE_STOP = 525;
const MCI_MODE_PLAY = 526;
const MCI_MODE_PAUSE = 529;
const MCI_FORMAT_MILLISECONDS = 0;
const MCI_DEVTYPE_SEQUENCER = 523;
const MCI_ALL_DEVICE_ID: u32 = 0xFFFFFFFF;

const MM_MCINOTIFY = 0x3B9;
const MCI_NOTIFY_SUCCESSFUL = 1;
const MCI_NOTIFY_SUPERSEDED = 2;
const MCI_NOTIFY_ABORTED = 4;

// The parameter blocks (MCI_..._PARMS), the callback first
const Open = extern struct { callback: usize, device: u32, kind: usize, element: usize, alias: usize };
const Play = extern struct { callback: usize, from: u32, to: u32 };
const Seek = extern struct { callback: usize, to: u32 };
const Status = extern struct { callback: usize, ret: usize, item: u32, track: u32 };
const Info = extern struct { callback: usize, ret: usize, size: u32 };
const Sysinfo = extern struct { callback: usize, ret: usize, size: u32, number: u32, kind: u32 };
const Set = extern struct { callback: usize, time_format: u32, audio: u32 };
const Caps = extern struct { callback: usize, ret: u32, item: u32 };

const Name = struct {
    b: [260]u8 = undefined,
    n: usize = 0,

    fn of(s: []const u8) Name {
        var x: Name = .{};
        x.n = @min(s.len, x.b.len);
        @memcpy(x.b[0..x.n], s[0..x.n]);
        return x;
    }

    fn get(x: *const Name) []const u8 {
        return x.b[0..x.n];
    }
};

const Dev = struct {
    id: u32,
    name: Name, // its alias, or its file as given
    file: Name,
    out: *midi.Out,
    paused: bool = false,
    at_end: bool = false,
    // the window the play in progress tells:
    notify: std.atomic.Value(usize) = .init(0),
};

const max = 16;
var devs: [max]?*Dev = @splat(null);
var table: midi.Spin = .{};

fn devOf(id: u32) ?*Dev {
    if (id == 0 or id > max) return null;
    return devs[id - 1];
}

fn byName(name: []const u8) ?*Dev {
    for (devs[0..]) |d| if (d) |x| if (std.ascii.eqlIgnoreCase(x.name.get(), name)) return x;
    return null;
}

fn post(hwnd: usize, flag: usize, id: u32) void {
    if (hwnd == 0) return;
    if (core.U()) |u| _ = u.PostMessageW(hwnd, MM_MCINOTIFY, flag, @bitCast(@as(usize, id)));
}

// The play in progress told it was cut short: superseded by a
// play that tells too, aborted by anything else
fn cut(d: *Dev, superseded: bool) void {
    const h = d.notify.swap(0, .acq_rel);
    post(h, if (superseded) MCI_NOTIFY_SUPERSEDED else MCI_NOTIFY_ABORTED, d.id);
}

// From the render thread: the song reached its end (or the play's)
fn ended(ctx: usize) void {
    const d: *Dev = @ptrFromInt(ctx);
    post(d.notify.swap(0, .acq_rel), MCI_NOTIFY_SUCCESSFUL, d.id);
}

// THE SEQUENCER

const midi_exts = [_][]const u8{ ".mid", ".midi", ".rmi", ".kar", ".smf" };
const other_types = [_][]const u8{ "waveaudio", "cdaudio", "avivideo", "mpegvideo", "videodisc", "vcr", "overlay", "dat", "scanner", "animation", "digitalvideo", "other" };

fn isType(s: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(s, "sequencer")) return true;
    for (other_types) |t| if (std.ascii.eqlIgnoreCase(s, t)) return true;
    return false;
}

fn isMidiFile(s: []const u8) bool {
    for (midi_exts) |e| if (std.ascii.endsWithIgnoreCase(s, e)) return true;
    return false;
}

// RMID's RIFF: its "data" chunk is the Standard MIDI File
fn smfOf(b: []const u8) []const u8 {
    if (b.len < 12 or !std.mem.eql(u8, b[0..4], "RIFF") or !std.mem.eql(u8, b[8..12], "RMID")) return b;
    var at: usize = 12;
    while (at + 8 <= b.len) {
        const size = std.mem.readInt(u32, b[at + 4 ..][0..4], .little);
        const from = at + 8;
        if (std.mem.eql(u8, b[at..][0..4], "data")) return b[from..@min(from + size, b.len)];
        at = from + size + (size & 1);
    }
    return b;
}

fn openDev(kind_in: ?[]const u8, element_in: ?[]const u8, alias: ?[]const u8) !u32 {
    var kind = kind_in;
    var element = element_in;
    if (kind) |k| if (std.mem.indexOfScalar(u8, k, '!')) |i| {
        // "type!element":
        kind = k[0..i];
        element = k[i + 1 ..];
    };
    if (kind) |k| {
        if (!std.ascii.eqlIgnoreCase(k, "sequencer"))
            return if (isType(k)) error.CannotLoadDriver else error.InvalidDeviceName;
    } else {
        const e = element orelse return error.InvalidDeviceName;
        if (!isMidiFile(e)) return if (std.fs.path.extension(e).len == 0) error.ExtensionNotFound else error.CannotLoadDriver;
    }
    const file = element orelse return error.FilenameRequired;
    const name = alias orelse file;
    table.take();
    const taken = byName(name) != null;
    const slot = for (devs[0..], 0..) |d, i| {
        if (d == null) break i;
    } else max;
    table.give();
    if (taken) return if (alias != null) error.DuplicateAlias else error.DeviceOpen;
    if (slot == max) return error.OutOfMemory;
    const bytes = core.readFile(file) orelse return error.FileNotFound;
    defer a.free(bytes);
    const out = midi.open(.song) catch |e| return switch (e) {
        error.NoDriver => error.CannotLoadDriver,
        error.Allocated => error.Hardware,
        error.NoMemory => error.OutOfMemory,
    };
    const smf = smfOf(bytes);
    out.take();
    const bad = smf.len == 0 or smf.len > std.math.maxInt(c_int) or midi.api().?.load_memory(out.synth, smf.ptr, @intCast(smf.len)) != 0;
    out.give();
    if (bad) {
        midi.close(out);
        return error.InvalidFile;
    }
    const d = a.create(Dev) catch {
        midi.close(out);
        return error.OutOfMemory;
    };
    d.* = .{ .id = 0, .name = .of(name), .file = .of(file), .out = out };
    out.on_end = ended;
    out.end_ctx = @intFromPtr(d);
    table.take();
    const at = for (devs[0..], 0..) |x, i| {
        if (x == null) break i;
    } else max;
    if (at < max) {
        d.id = @intCast(at + 1);
        devs[at] = d;
    }
    table.give();
    if (at == max) {
        midi.close(out);
        a.destroy(d);
        return error.OutOfMemory;
    }
    return d.id;
}

fn closeDev(d: *Dev) void {
    cut(d, false);
    table.take();
    devs[d.id - 1] = null;
    table.give();
    midi.close(d.out);
    a.destroy(d);
}

fn closeAll() void {
    for (devs[0..]) |d| if (d) |x| closeDev(x);
}

fn lengthOf(d: *Dev) u32 {
    return midi.api().?.length_ms(d.out.synth);
}

// The song's place (under its lock)
fn placeOf(d: *Dev) u32 {
    const L = midi.api().?;
    const len = L.length_ms(d.out.synth);
    return if (d.at_end) len else @min(L.position_ms(d.out.synth), len);
}

fn halt(d: *Dev, pause: bool) void {
    cut(d, false);
    const o = d.out;
    o.take();
    if (o.song_on) o.notesOff();
    o.song_on = false;
    o.tail = false;
    o.give();
    d.paused = pause;
}

// To ms (from the start, skipping through), or to the end
fn seekTo(d: *Dev, to: ?u32) void {
    halt(d, false);
    const L = midi.api().?;
    const o = d.out;
    o.take();
    defer o.give();
    const len = L.length_ms(o.synth);
    const t = to orelse len;
    d.at_end = t >= len;
    if (d.at_end) return;
    L.restart(o.synth);
    var scratch: [2 * 1024]i16 = undefined;
    while (L.position_ms(o.synth) < t) L.render(o.synth, &scratch, 1024, 0);
}

fn play(d: *Dev, from: ?u32, to: ?u32, notify: usize, wait: bool) u32 {
    const len = lengthOf(d);
    if (from) |f| {
        if (f > len) return MCIERR_OUTOFRANGE;
        seekTo(d, f);
    }
    const end = to orelse len;
    if (end > len) return MCIERR_OUTOFRANGE;
    cut(d, notify != 0);
    const o = d.out;
    o.take();
    const at = placeOf(d);
    if (end < at) {
        o.give();
        return MCIERR_OUTOFRANGE;
    }
    d.paused = false;
    if (at >= end) {
        o.give();
        post(notify, MCI_NOTIFY_SUCCESSFUL, d.id);
        return 0;
    }
    d.notify.store(notify, .release);
    o.end_ms = end;
    o.song_on = true;
    o.tail = false;
    o.give();
    o.wakeUp();
    if (wait) while (playing(d)) K().Sleep(20);
    return 0;
}

fn resumeDev(d: *Dev) void {
    if (!d.paused) return;
    const o = d.out;
    o.take();
    d.paused = false;
    o.song_on = true;
    o.give();
    o.wakeUp();
}

fn playing(d: *Dev) bool {
    d.out.take();
    defer d.out.give();
    return d.out.song_on;
}

fn mute(d: *Dev, off: bool) void {
    d.out.take();
    midi.api().?.set_volume(d.out.synth, if (off) 0 else 100);
    d.out.give();
}

fn status(d: *Dev, item: u32, start: bool) ?usize {
    return switch (item) {
        MCI_STATUS_LENGTH => lengthOf(d),
        MCI_STATUS_POSITION => if (start) 0 else blk: {
            d.out.take();
            defer d.out.give();
            break :blk placeOf(d);
        },
        MCI_STATUS_NUMBER_OF_TRACKS, MCI_STATUS_CURRENT_TRACK => 1,
        MCI_STATUS_MODE => if (playing(d)) MCI_MODE_PLAY else if (d.paused) MCI_MODE_PAUSE else MCI_MODE_STOP,
        MCI_STATUS_MEDIA_PRESENT, MCI_STATUS_READY => 1,
        MCI_STATUS_TIME_FORMAT => MCI_FORMAT_MILLISECONDS,
        MCI_SEQ_STATUS_PORT => MCI_SEQ_MAPPER,
        else => null,
    };
}

// MCI_GETDEVCAPS_...: can record, has audio, has video, its type,
// uses files, compound, can eject, can play, can save
fn capability(item: u32) ?u32 {
    return switch (item) {
        1, 3, 7, 9 => 0,
        2, 5, 6, 8 => 1,
        4 => MCI_DEVTYPE_SEQUENCER,
        else => null,
    };
}

const product = "ZDOS MIDI sequencer";

// BY COMMANDS (mciSendCommand)

fn str(p: usize, wide: bool, buf: []u8) ?[]const u8 {
    if (p == 0) return null;
    if (wide) return w.fromWide(@ptrFromInt(p), -1, buf);
    const s = std.mem.span(@as([*:0]const u8, @ptrFromInt(p)));
    return s[0..@min(s.len, buf.len)];
}

// s into the program's buffer (size units, the 0 included)
fn giveStr(out: usize, size: usize, s: []const u8, wide: bool) u32 {
    if (out == 0) return MCIERR_NULL_PARAMETER_BLOCK;
    if (size == 0 or s.len + 1 > size) return MCIERR_PARAM_OVERFLOW;
    if (wide) {
        const p: [*]u16 = @ptrFromInt(out);
        const k = w.toWide(s, p[0..size]);
        p[k] = 0;
    } else {
        const p: [*]u8 = @ptrFromInt(out);
        @memcpy(p[0..s.len], s);
        p[s.len] = 0;
    }
    return 0;
}

fn errorOf(e: anyerror) u32 {
    return switch (e) {
        error.CannotLoadDriver => MCIERR_CANNOT_LOAD_DRIVER,
        error.InvalidDeviceName => MCIERR_INVALID_DEVICE_NAME,
        error.ExtensionNotFound => MCIERR_EXTENSION_NOT_FOUND,
        error.FilenameRequired => MCIERR_FILENAME_REQUIRED,
        error.DuplicateAlias => MCIERR_DUPLICATE_ALIAS,
        error.DeviceOpen => MCIERR_DEVICE_OPEN,
        error.FileNotFound => MCIERR_FILE_NOT_FOUND,
        error.Hardware => MCIERR_HARDWARE,
        error.InvalidFile => MCIERR_INVALID_FILE,
        else => MCIERR_OUT_OF_MEMORY,
    };
}

fn block(comptime T: type, parms: usize) ?*align(1) T {
    return if (parms == 0) null else @ptrFromInt(parms);
}

fn openCommand(flags: u32, parms: usize, wide: bool) u32 {
    const p = block(Open, parms) orelse return MCIERR_NULL_PARAMETER_BLOCK;
    if (flags & MCI_OPEN_ELEMENT_ID != 0) return MCIERR_UNSUPPORTED_FUNCTION;
    var kb: [64]u8 = undefined;
    var eb: [520]u8 = undefined;
    var ab: [128]u8 = undefined;
    const kind: ?[]const u8 = if (flags & MCI_OPEN_TYPE_ID != 0)
        (if (p.kind & 0xFFFF == MCI_DEVTYPE_SEQUENCER) "sequencer" else return MCIERR_CANNOT_LOAD_DRIVER)
    else if (flags & MCI_OPEN_TYPE != 0) str(p.kind, wide, &kb) else null;
    const element = if (flags & MCI_OPEN_ELEMENT != 0) str(p.element, wide, &eb) else null;
    const alias = if (flags & MCI_OPEN_ALIAS != 0) str(p.alias, wide, &ab) else null;
    p.device = openDev(kind, element, alias) catch |e| return errorOf(e);
    return 0;
}

fn sysinfoCommand(flags: u32, parms: usize, wide: bool) u32 {
    const p = block(Sysinfo, parms) orelse return MCIERR_NULL_PARAMETER_BLOCK;
    const seq = p.kind == MCI_DEVTYPE_SEQUENCER or p.kind == 0;
    var open_n: u32 = 0;
    for (devs[0..]) |d| open_n += @intFromBool(d != null);
    if (flags & MCI_SYSINFO_QUANTITY != 0) {
        if (p.ret == 0) return MCIERR_NULL_PARAMETER_BLOCK;
        const r: *align(1) u32 = @ptrFromInt(p.ret);
        r.* = if (!seq) 0 else if (flags & MCI_SYSINFO_OPEN != 0) open_n else 1;
        return 0;
    }
    if (flags & MCI_SYSINFO_NAME != 0) {
        if (!seq or p.number == 0) return MCIERR_OUTOFRANGE;
        if (flags & MCI_SYSINFO_OPEN == 0) {
            if (p.number != 1) return MCIERR_OUTOFRANGE;
            return giveStr(p.ret, p.size, "sequencer", wide);
        }
        var n: u32 = 0;
        for (devs[0..]) |d| if (d) |x| {
            n += 1;
            if (n == p.number) return giveStr(p.ret, p.size, x.name.get(), wide);
        };
        return MCIERR_OUTOFRANGE;
    }
    return MCIERR_MISSING_PARAMETER;
}

fn command(id: u32, msg: UINT, flags: u32, parms: usize, wide: bool) u32 {
    const hwnd: usize = if (parms != 0 and flags & MCI_NOTIFY != 0) @as(*align(1) const usize, @ptrFromInt(parms)).* else 0;
    switch (msg) {
        MCI_OPEN => {
            const r = openCommand(flags, parms, wide);
            if (r == 0) post(hwnd, MCI_NOTIFY_SUCCESSFUL, block(Open, parms).?.device);
            return r;
        },
        MCI_SYSINFO => return sysinfoCommand(flags, parms, wide),
        else => {},
    }
    if (id == MCI_ALL_DEVICE_ID) {
        if (msg != MCI_CLOSE) return MCIERR_CANNOT_USE_ALL;
        closeAll();
        post(hwnd, MCI_NOTIFY_SUCCESSFUL, id);
        return 0;
    }
    const d = devOf(id) orelse return MCIERR_INVALID_DEVICE_ID;
    const r: u32 = switch (msg) {
        MCI_CLOSE => {
            closeDev(d);
            post(hwnd, MCI_NOTIFY_SUCCESSFUL, id);
            return 0;
        },
        MCI_PLAY => {
            const p = block(Play, parms);
            const from: ?u32 = if (flags & MCI_FROM != 0) (p orelse return MCIERR_NULL_PARAMETER_BLOCK).from else null;
            const to: ?u32 = if (flags & MCI_TO != 0) (p orelse return MCIERR_NULL_PARAMETER_BLOCK).to else null;
            return play(d, from, to, hwnd, flags & MCI_WAIT != 0);
        },
        MCI_STOP => blk: {
            halt(d, false);
            break :blk 0;
        },
        MCI_PAUSE => blk: {
            halt(d, true);
            break :blk 0;
        },
        MCI_RESUME => blk: {
            resumeDev(d);
            break :blk 0;
        },
        MCI_CUE => 0,
        MCI_SEEK => blk: {
            if (flags & MCI_SEEK_TO_START != 0) seekTo(d, 0) else if (flags & MCI_SEEK_TO_END != 0) seekTo(d, null) else if (flags & MCI_TO != 0) {
                const p = block(Seek, parms) orelse return MCIERR_NULL_PARAMETER_BLOCK;
                if (p.to > lengthOf(d)) return MCIERR_OUTOFRANGE;
                seekTo(d, p.to);
            } else return MCIERR_MISSING_PARAMETER;
            break :blk 0;
        },
        MCI_STATUS => blk: {
            const p = block(Status, parms) orelse return MCIERR_NULL_PARAMETER_BLOCK;
            if (flags & MCI_STATUS_ITEM == 0) return MCIERR_MISSING_PARAMETER;
            p.ret = status(d, p.item, flags & MCI_STATUS_START != 0) orelse return MCIERR_UNSUPPORTED_FUNCTION;
            break :blk 0;
        },
        MCI_GETDEVCAPS => blk: {
            const p = block(Caps, parms) orelse return MCIERR_NULL_PARAMETER_BLOCK;
            if (flags & MCI_GETDEVCAPS_ITEM == 0) return MCIERR_MISSING_PARAMETER;
            p.ret = capability(p.item) orelse return MCIERR_UNSUPPORTED_FUNCTION;
            break :blk 0;
        },
        MCI_INFO => blk: {
            const p = block(Info, parms) orelse return MCIERR_NULL_PARAMETER_BLOCK;
            const s = if (flags & MCI_INFO_PRODUCT != 0) product else if (flags & MCI_INFO_FILE != 0) d.file.get() else return MCIERR_MISSING_PARAMETER;
            break :blk giveStr(p.ret, p.size, s, wide);
        },
        MCI_SET => blk: {
            const p = block(Set, parms) orelse return MCIERR_NULL_PARAMETER_BLOCK;
            if (flags & (MCI_SET_DOOR_OPEN | MCI_SET_DOOR_CLOSED) != 0) return MCIERR_UNSUPPORTED_FUNCTION;
            if (flags & MCI_SET_TIME_FORMAT != 0 and p.time_format != MCI_FORMAT_MILLISECONDS) return MCIERR_BAD_TIME_FORMAT;
            if (flags & MCI_SET_AUDIO != 0 and flags & (MCI_SET_ON | MCI_SET_OFF) != 0) mute(d, flags & MCI_SET_OFF != 0);
            break :blk 0;
        },
        else => MCIERR_UNSUPPORTED_FUNCTION,
    };
    if (r == 0) post(hwnd, MCI_NOTIFY_SUCCESSFUL, id);
    return r;
}

pub fn mciSendCommandA(id: UINT, msg: UINT, flags: usize, parms: usize) callconv(cc) u32 {
    return command(id, msg, @truncate(flags), parms, false);
}

pub fn mciSendCommandW(id: UINT, msg: UINT, flags: usize, parms: usize) callconv(cc) u32 {
    return command(id, msg, @truncate(flags), parms, true);
}

fn idOf(name: []const u8) u32 {
    if (std.ascii.eqlIgnoreCase(name, "all")) return MCI_ALL_DEVICE_ID;
    table.take();
    defer table.give();
    return if (byName(name)) |d| d.id else 0;
}

pub fn mciGetDeviceIDA(name: ?[*:0]const u8) callconv(cc) u32 {
    return idOf(std.mem.span(name orelse return 0));
}

pub fn mciGetDeviceIDW(name: ?[*:0]const u16) callconv(cc) u32 {
    var b: [520]u8 = undefined;
    return idOf(w.fromWide(name orelse return 0, -1, &b));
}

// BY STRINGS (mciSendString): "verb device words...", quotes
// around a word with spaces; the answer as text

const Words = struct {
    list: [32][]const u8 = undefined,
    n: usize = 0,
    notify: bool = false,
    wait: bool = false,

    fn at(ws: *const Words, i: usize) ?[]const u8 {
        return if (i < ws.n) ws.list[i] else null;
    }

    fn is(ws: *const Words, i: usize, s: []const u8) bool {
        return if (ws.at(i)) |x| std.ascii.eqlIgnoreCase(x, s) else false;
    }
};

fn split(s: []const u8) !Words {
    var ws: Words = .{};
    var i: usize = 0;
    while (true) {
        while (i < s.len and (s[i] == ' ' or s[i] == '\t')) i += 1;
        if (i >= s.len) break;
        var word: []const u8 = undefined;
        if (s[i] == '"') {
            const end = std.mem.indexOfScalarPos(u8, s, i + 1, '"') orelse return error.NoClosingQuote;
            word = s[i + 1 .. end];
            i = end + 1;
        } else {
            const from = i;
            while (i < s.len and s[i] != ' ' and s[i] != '\t') i += 1;
            word = s[from..i];
        }
        // "notify" and "wait" anywhere past the device:
        if (ws.n >= 2 and std.ascii.eqlIgnoreCase(word, "notify")) ws.notify = true else if (ws.n >= 2 and std.ascii.eqlIgnoreCase(word, "wait")) ws.wait = true else {
            if (ws.n == ws.list.len) return error.TooMany;
            ws.list[ws.n] = word;
            ws.n += 1;
        }
    }
    return ws;
}

fn number(s: ?[]const u8) !u32 {
    return std.fmt.parseInt(u32, s orelse return error.Missing, 10) catch error.BadInteger;
}

// The answer's text (into the program's buffer)
const Answer = struct {
    ptr: usize,
    size: usize,
    wide: bool,

    fn give(r: Answer, s: []const u8) u32 {
        if (r.ptr == 0) return 0;
        return giveStr(r.ptr, r.size, s, r.wide);
    }

    fn num(r: Answer, v: usize) u32 {
        var b: [24]u8 = undefined;
        return r.give(std.fmt.bufPrint(&b, "{d}", .{v}) catch unreachable);
    }

    fn yes(r: Answer, v: bool) u32 {
        return r.give(if (v) "true" else "false");
    }
};

// The words from i on, joined by single spaces (lower case),
// "track n" left out
fn phrase(ws: *const Words, i: usize, buf: []u8) []const u8 {
    var n: usize = 0;
    var k = i;
    while (k < ws.n) : (k += 1) {
        if (ws.is(k, "track")) {
            k += 1;
            continue;
        }
        const x = ws.list[k];
        if (n > 0 and n < buf.len) {
            buf[n] = ' ';
            n += 1;
        }
        for (x) |c| {
            if (n == buf.len) break;
            buf[n] = std.ascii.toLower(c);
            n += 1;
        }
    }
    return buf[0..n];
}

fn openString(ws: *const Words, ans: Answer, hwnd: usize) u32 {
    const first = ws.at(1) orelse return MCIERR_MISSING_COMMAND_STRING;
    var kind: ?[]const u8 = null;
    var alias: ?[]const u8 = null;
    var i: usize = 2;
    while (i < ws.n) : (i += 1) {
        if (ws.is(i, "type")) {
            i += 1;
            kind = ws.at(i) orelse return MCIERR_MISSING_PARAMETER;
        } else if (ws.is(i, "alias")) {
            i += 1;
            alias = ws.at(i) orelse return MCIERR_MISSING_PARAMETER;
        } else if (ws.is(i, "style") or ws.is(i, "parent") or ws.is(i, "buffer")) {
            i += 1;
        } else if (!ws.is(i, "shareable")) return MCIERR_UNRECOGNIZED_KEYWORD;
    }
    var element: ?[]const u8 = first;
    if (kind == null and std.mem.indexOfScalar(u8, first, '!') == null and isType(first)) {
        kind = first;
        element = null;
    } else if (kind == null and std.mem.indexOfScalar(u8, first, '!') != null) {
        kind = first;
        element = null;
    }
    const id = openDev(kind, element, alias) catch |e| return errorOf(e);
    post(hwnd, MCI_NOTIFY_SUCCESSFUL, id);
    return ans.num(id);
}

fn sysinfoString(ws: *const Words, ans: Answer) u32 {
    const kind = ws.at(1) orelse return MCIERR_MISSING_PARAMETER;
    const seq = std.ascii.eqlIgnoreCase(kind, "sequencer") or std.ascii.eqlIgnoreCase(kind, "all");
    const open_only = ws.is(ws.n - 1, "open");
    var open_n: usize = 0;
    for (devs[0..]) |d| open_n += @intFromBool(d != null);
    if (ws.is(2, "quantity")) return ans.num(if (!seq) 0 else if (open_only) open_n else 1);
    if (ws.is(2, "name")) {
        const n = number(ws.at(3)) catch return MCIERR_BAD_INTEGER;
        if (!seq or n == 0) return MCIERR_OUTOFRANGE;
        if (!open_only) return if (n == 1) ans.give("sequencer") else MCIERR_OUTOFRANGE;
        var k: usize = 0;
        for (devs[0..]) |d| if (d) |x| {
            k += 1;
            if (k == n) return ans.give(x.name.get());
        };
        return MCIERR_OUTOFRANGE;
    }
    return MCIERR_MISSING_PARAMETER;
}

fn statusString(d: *Dev, ws: *const Words, ans: Answer) u32 {
    var b: [64]u8 = undefined;
    const p = phrase(ws, 2, &b);
    const eq = std.mem.eql;
    if (eq(u8, p, "mode")) return ans.give(switch (status(d, MCI_STATUS_MODE, false).?) {
        MCI_MODE_PLAY => "playing",
        MCI_MODE_PAUSE => "paused",
        else => "stopped",
    });
    if (eq(u8, p, "time format")) return ans.give("milliseconds");
    if (eq(u8, p, "ready") or eq(u8, p, "media present")) return ans.yes(true);
    if (eq(u8, p, "port")) return ans.give("mapper");
    const item: u32 = if (eq(u8, p, "length")) MCI_STATUS_LENGTH else if (eq(u8, p, "position")) MCI_STATUS_POSITION else if (eq(u8, p, "start position")) return ans.num(0) else if (eq(u8, p, "number of tracks")) MCI_STATUS_NUMBER_OF_TRACKS else if (eq(u8, p, "current track")) MCI_STATUS_CURRENT_TRACK else return if (p.len == 0) MCIERR_MISSING_PARAMETER else MCIERR_UNRECOGNIZED_KEYWORD;
    return ans.num(status(d, item, false).?);
}

fn capabilityString(ws: *const Words, ans: Answer) u32 {
    var b: [64]u8 = undefined;
    const p = phrase(ws, 2, &b);
    const names = [_][]const u8{ "can record", "has audio", "has video", "device type", "uses files", "compound device", "can eject", "can play", "can save" };
    for (names, 1..) |n, item| if (std.mem.eql(u8, p, n)) {
        if (item == 4) return ans.give("sequencer");
        return ans.yes(capability(@intCast(item)).? != 0);
    };
    return if (p.len == 0) MCIERR_MISSING_PARAMETER else MCIERR_UNRECOGNIZED_KEYWORD;
}

fn setString(d: *Dev, ws: *const Words) u32 {
    var i: usize = 2;
    if (i >= ws.n) return MCIERR_MISSING_PARAMETER;
    while (i < ws.n) {
        if (ws.is(i, "time") and ws.is(i + 1, "format")) {
            if (!ws.is(i + 2, "milliseconds") and !ws.is(i + 2, "ms")) return MCIERR_BAD_TIME_FORMAT;
            i += 3;
        } else if (ws.is(i, "audio")) {
            // "audio [all|left|right] on|off":
            i += 1;
            if (ws.is(i, "all") or ws.is(i, "left") or ws.is(i, "right")) i += 1;
            if (ws.is(i, "on")) mute(d, false) else if (ws.is(i, "off")) mute(d, true) else return MCIERR_MISSING_PARAMETER;
            i += 1;
        } else if (ws.is(i, "tempo") or ws.is(i, "port") or ws.is(i, "slave") or ws.is(i, "master") or ws.is(i, "offset")) {
            i += 2; // the sequencer's own: kept as they are
        } else if (ws.is(i, "door")) return MCIERR_UNSUPPORTED_FUNCTION else return MCIERR_UNRECOGNIZED_KEYWORD;
    }
    return 0;
}

fn sendString(cmd: []const u8, ans: Answer, hwnd_in: usize) u32 {
    if (ans.ptr != 0 and ans.size > 0) _ = ans.give("");
    const ws = split(cmd) catch |e| return if (e == error.NoClosingQuote) MCIERR_NO_CLOSING_QUOTE else MCIERR_PARAM_OVERFLOW;
    const verb = ws.at(0) orelse return MCIERR_MISSING_COMMAND_STRING;
    const hwnd = if (ws.notify) hwnd_in else 0;
    const is = std.ascii.eqlIgnoreCase;
    if (is(verb, "open")) return openString(&ws, ans, hwnd);
    if (is(verb, "sysinfo")) return sysinfoString(&ws, ans);
    const name = ws.at(1) orelse return MCIERR_MISSING_PARAMETER;
    if (is(verb, "close") and is(name, "all")) {
        closeAll();
        post(hwnd, MCI_NOTIFY_SUCCESSFUL, MCI_ALL_DEVICE_ID);
        return 0;
    }
    table.take();
    var dev = byName(name);
    table.give();
    // "play file.mid" opens it (as its name):
    if (dev == null and is(verb, "play") and isMidiFile(name)) {
        const id = openDev(null, name, null) catch |e| return errorOf(e);
        dev = devOf(id);
    }
    const d = dev orelse return MCIERR_INVALID_DEVICE_NAME;
    const id = d.id;
    var r: u32 = 0;
    if (is(verb, "play")) {
        var from: ?u32 = null;
        var to: ?u32 = null;
        var i: usize = 2;
        while (i < ws.n) : (i += 2) {
            const v = number(ws.at(i + 1)) catch |e| return if (e == error.Missing) MCIERR_MISSING_PARAMETER else MCIERR_BAD_INTEGER;
            if (ws.is(i, "from")) from = v else if (ws.is(i, "to")) to = v else return MCIERR_UNRECOGNIZED_KEYWORD;
        }
        return play(d, from, to, hwnd, ws.wait);
    } else if (is(verb, "close")) {
        closeDev(d);
    } else if (is(verb, "stop")) {
        halt(d, false);
    } else if (is(verb, "pause")) {
        halt(d, true);
    } else if (is(verb, "resume")) {
        resumeDev(d);
    } else if (is(verb, "cue")) {} else if (is(verb, "seek")) {
        if (!ws.is(2, "to")) return MCIERR_MISSING_PARAMETER;
        if (ws.is(3, "start")) seekTo(d, 0) else if (ws.is(3, "end")) seekTo(d, null) else {
            const v = number(ws.at(3)) catch return MCIERR_BAD_INTEGER;
            if (v > lengthOf(d)) return MCIERR_OUTOFRANGE;
            seekTo(d, v);
        }
    } else if (is(verb, "status")) {
        r = statusString(d, &ws, ans);
    } else if (is(verb, "capability")) {
        r = capabilityString(&ws, ans);
    } else if (is(verb, "info")) {
        r = if (ws.is(2, "product")) ans.give(product) else if (ws.is(2, "file")) ans.give(d.file.get()) else MCIERR_MISSING_PARAMETER;
    } else if (is(verb, "set")) {
        r = setString(d, &ws);
    } else return MCIERR_UNRECOGNIZED_COMMAND;
    if (r == 0) post(hwnd, MCI_NOTIFY_SUCCESSFUL, id);
    return r;
}

pub fn mciSendStringA(cmd: ?[*:0]const u8, ret: ?[*]u8, n: UINT, hwnd: HWND) callconv(cc) u32 {
    const s = std.mem.span(cmd orelse return MCIERR_MISSING_COMMAND_STRING);
    return sendString(s, .{ .ptr = @intFromPtr(ret), .size = n, .wide = false }, hwnd);
}

pub fn mciSendStringW(cmd: ?[*:0]const u16, ret: ?[*]u16, n: UINT, hwnd: HWND) callconv(cc) u32 {
    var b: [1024]u8 = undefined;
    const s = w.fromWide(cmd orelse return MCIERR_MISSING_COMMAND_STRING, -1, &b);
    return sendString(s, .{ .ptr = @intFromPtr(ret), .size = n, .wide = true }, hwnd);
}
