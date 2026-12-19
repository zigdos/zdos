const std = @import("std");
const app = @import("../settings.zig");
const zdos = @import("../zdos/zdos.zig");
const sound = @import("../zdos/sound.zig");
const abi = @import("abi");
const gdi = @import("../zdos/gdi/gdi.zig");

const Rect = gdi.Rect;
const common = @import("common.zig");
const Edits = common.Edits;
const Geo = common.Geo;
const add = common.add;
const Page = common.Page;
const State = common.State;
const addText = common.addText;
const cfgValue = common.cfgValue;
const check = common.check;
const setNote = common.setNote;
const slider = common.slider;
const systemPath = common.systemPath;

// SOUNDRATE= offered (one more if SYSTEM.CFG has another)
const rates = [_]struct { value: []const u8, label: []const u8 }{
    .{ .value = "first", .label = "As the first program plays" },
    .{ .value = "first,22050", .label = "As the first program, at least 22050 Hz" },
    .{ .value = "first,44100", .label = "As the first program, at least 44100 Hz" },
    .{ .value = "22050", .label = "Always 22050 Hz" },
    .{ .value = "44100", .label = "Always 44100 Hz" },
    .{ .value = "48000", .label = "Always 48000 Hz" },
    .{ .value = "96000", .label = "Always 96000 Hz (if the card can)" },
};

// The outputs or inputs: auto, those there are, and the one set
const Devices = struct {
    const max = 16;
    ids: [max]struct { text: [32]u8 = undefined, len: usize = 0, label: [96]u8 = undefined } = undefined,
    items: [max][]const u8 = undefined,
    count: usize = 0,
    sel: ?usize = null,

    fn init(d: *Devices, now: []const u8, auto: []const u8) void {
        d.count = 0;
        d.sel = null;
        d.add(now, "auto", auto, "");
    }

    fn add(d: *Devices, now: []const u8, what: []const u8, label: []const u8, name: []const u8) void {
        if (d.count == max) return;
        const r = &d.ids[d.count];
        @memcpy(r.text[0..what.len], what);
        r.len = what.len;
        d.items[d.count] = if (name.len == 0) label else std.fmt.bufPrint(&r.label, "{s} ({s})", .{ label, name }) catch label;
        if (std.ascii.eqlIgnoreCase(now, what)) d.sel = d.count;
        d.count += 1;
    }

    // The dropdown, its index
    fn done(d: *Devices, st: *State, now: []const u8) usize {
        if (d.sel == null and now.len <= 32) d.add(now, now, "Not there now", now);
        return common.add(st, .{ .kind = .dropdown, .items = d.items[0..d.count], .sel = d.sel orelse 0 });
    }

    fn id(d: *const Devices, st: *State, widget: usize) []const u8 {
        const r = &d.ids[st.get(widget).sel orelse 0];
        return r.text[0..r.len];
    }
};
var outputs: Devices = .{};
var inputs: Devices = .{};

pub fn build(st: *State) void {
    const v = sound.volume();
    st.has_sound = v != null;
    var pb: [40]u8 = undefined;
    const text = app.readFile(systemPath(&pb), &common.cfg_buf) orelse "";
    const out = cfgValue(text, "SNDOUTPUT") orelse "auto";
    outputs.init(out, "Auto: USB, or headphones, or speakers");
    var k: u32 = 0;
    while (sound.outputInfo(k)) |o| : (k += 1) {
        const usb = o.kind == abi.sound_output.usb;
        outputs.add(out, o.id[0..o.id_len], sound.outputName(o.kind), if (usb) o.name[0..o.name_len] else "");
    }
    st.output = outputs.done(st, out);
    st.get(st.output).enabled = st.admin and st.has_sound;
    st.volume = slider(st, 0, 100, 1, @intCast(v orelse 0));
    st.get(st.volume).enabled = st.has_sound;
    const now = cfgValue(text, "SOUNDRATE") orelse "first";
    var sel: ?usize = null;
    for (rates, 0..) |r, i| {
        st.rate_items[i] = r.label;
        if (std.ascii.eqlIgnoreCase(r.value, now)) sel = i;
    }
    var n = rates.len;
    st.rate_other_len = 0;
    if (sel == null and now.len <= st.rate_other.len) {
        @memcpy(st.rate_other[0..now.len], now);
        st.rate_other_len = now.len;
        st.rate_items[n] = std.fmt.bufPrint(&st.rate_label, "As set: {s}", .{now}) catch "As set";
        sel = n;
        n += 1;
    }
    st.rate = add(st, .{ .kind = .dropdown, .items = st.rate_items[0..n], .sel = sel orelse 0 });
    const mixing = !std.ascii.eqlIgnoreCase(cfgValue(text, "MIXER") orelse "true", "false");
    st.mixer = check(st, "Mixing", mixing);
    st.get(st.mixer).enabled = st.admin;
    mixerChanged(st);
    buildRecording(st, cfgValue(text, "SNDINPUT") orelse "auto");
}

fn buildRecording(st: *State, now: []const u8) void {
    const v = sound.inputVolume();
    st.has_input = v != null;
    inputs.init(now, "Auto: a plugged one, else built-in");
    var i: u32 = 0;
    while (sound.inputInfo(i)) |in| : (i += 1) {
        inputs.add(now, in.id[0..in.id_len], sound.kindName(in.kind), in.name[0..in.name_len]);
    }
    st.input = inputs.done(st, now);
    st.get(st.input).enabled = st.admin and st.has_input;
    st.level = slider(st, 0, 100, 1, @intCast(v orelse 0));
    st.get(st.level).enabled = st.admin and st.has_input;
}

// Without the mixer: no rate to choose
fn mixerChanged(st: *State) void {
    st.get(st.rate).enabled = st.admin and st.get(st.mixer).checked;
}

// A WIDGET OF THE PAGE CHANGED: what follows from it
pub fn react(st: *State, i: usize) void {
    if (i == st.mixer) mixerChanged(st);
}

// THE PAGE'S PLACE: its widgets and texts from y0; its height.
// Headings with a selector or slider each, evenly apart.
pub fn place(st: *State, p: Page, g: Geo, y0: i32) i32 {
    const s = app.s;
    const w = s.px(320);
    const right = g.x0 + s.px(336); // beside the selectors and sliders
    const gap = s.px(10);
    var y = y0;
    if (!st.admin) {
        y = common.addWrapped(st, p, g.x0, y, g.cw, g.rh, "Only administrators (ADMINS) can change more than the output volume.", .dim) + s.px(6);
    }
    y = heading(st, p, g, y, "Output", if (st.has_sound) "" else "No sound card");
    st.get(st.output).rect = Rect.xywh(g.x0, y, w, g.fh);
    y = heading(st, p, g, y + g.fh + gap, "Output volume", "");
    st.get(st.volume).rect = Rect.xywh(g.x0, y, w, g.rh);
    st.volume_rect = Rect.xywh(right, y, s.px(80), g.rh);
    y = heading(st, p, g, y + g.rh + gap, "Sample rate", "Changes when no program plays");
    st.get(st.rate).rect = Rect.xywh(g.x0, y, w, g.fh);
    st.get(st.mixer).rect = Rect.xywh(right, y, g.x0 + g.cw - right, g.fh);
    y = heading(st, p, g, y + g.fh + gap, "Recording", if (st.has_input) "" else "No sound card that records");
    st.get(st.input).rect = Rect.xywh(g.x0, y, w, g.fh);
    y = heading(st, p, g, y + g.fh + gap, "Recording volume", "");
    st.get(st.level).rect = Rect.xywh(g.x0, y, w, g.rh);
    st.level_rect = Rect.xywh(right, y, s.px(80), g.rh);
    return y + g.rh - y0;
}

// A heading, a note dimmed on the same line; the y under it
fn heading(st: *State, p: Page, g: Geo, y: i32, label: []const u8, note: []const u8) i32 {
    addText(st, p, Rect.xywh(g.x0, y, g.cw, g.rh), label, .bold);
    if (note.len > 0) {
        const bf = app.font(gdi.Theme.text_size, 600) orelse app.ui();
        const at = if (bf) |f| f.measure(label) + app.s.px(10) else app.s.px(120);
        addText(st, p, Rect.xywh(g.x0 + at, y, g.cw - at, g.rh), note, .dim);
    }
    return y + g.rh;
}

// The output and recording volumes, in percent
pub fn draw(st: *State, pc: *gdi.Canvas, f: *gdi.Font) void {
    if (st.has_sound) percent(st, pc, f, st.volume_rect, st.volume);
    if (st.has_input) percent(st, pc, f, st.level_rect, st.level);
}

fn percent(st: *State, pc: *gdi.Canvas, f: *gdi.Font, r: Rect, i: usize) void {
    var b: [16]u8 = undefined;
    st.ui.textMid(pc, f, r, r.left, std.fmt.bufPrint(&b, "{d}%", .{st.get(i).pos}) catch "", app.t.text);
}

// An admin: system settings, into SYSTEM.CFG and the kernel
pub fn adminRate(st: *State, e: *Edits) void {
    e.section = "Sound";
    const on = st.get(st.mixer).checked;
    e.set("MIXER", if (on) "true" else "false");
    const k = st.get(st.rate).sel orelse 0;
    const rate = if (!on) "first" else if (k < rates.len) rates[k].value else st.rate_other[0..st.rate_other_len];
    if (on) {
        e.section = "Sound";
        e.set("SOUNDRATE", rate);
    }
    const output = outputs.id(st, st.output);
    e.set("SNDOUTPUT", output);
    if (st.has_input) adminRecording(st, e);
    if (!st.has_sound) return;
    sound.configure(on, rate) catch |err| setNote(st, true, "Mixing: {s}", .{zdos.message(err)});
    sound.setOutput(output) catch |err| setNote(st, true, "Output: {s}", .{zdos.message(err)});
}

fn adminRecording(st: *State, e: *Edits) void {
    const id = inputs.id(st, st.input);
    const level: u32 = @intCast(st.get(st.level).pos);
    var b: [8]u8 = undefined;
    e.set("SNDINPUT", id);
    e.set("RECVOLUME", std.fmt.bufPrint(&b, "{d}", .{level}) catch return);
    sound.setInput(id) catch |err| setNote(st, true, "Recording: {s}", .{zdos.message(err)});
    sound.setInputVolume(level) catch |err| setNote(st, true, "Recording: {s}", .{zdos.message(err)});
}

// The volume at once; true: the user's to save
pub fn apply(st: *State) bool {
    const v = st.get(st.volume).pos;
    sound.setVolume(@intCast(v)) catch |err| setNote(st, true, "Volume: {s}", .{zdos.message(err)});
    app.config.volume = @intCast(v);
    return true;
}
