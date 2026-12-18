const std = @import("std");
const app = @import("../settings.zig");
const zdos = @import("../zdos/zdos.zig");
const sound = @import("../zdos/sound.zig");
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

// SNDOUTPUT=, in sound.OutputMode order
const outputs = [_]struct { value: []const u8, label: []const u8 }{
    .{ .value = "auto", .label = "Headphones when plugged, else speakers" },
    .{ .value = "both", .label = "Speakers and headphones" },
    .{ .value = "headphones", .label = "Headphones only" },
    .{ .value = "speakers", .label = "Speakers only" },
};
var output_items: [outputs.len][]const u8 = undefined;

// The inputs: auto, those there are, and the one set
const max_inputs = 16;
const InputRow = struct { id: [32]u8 = undefined, id_len: usize = 0, label: [96]u8 = undefined };
var input_rows: [max_inputs]InputRow = undefined;
var input_items: [max_inputs][]const u8 = undefined;
var input_count: usize = 0;

pub fn build(st: *State) void {
    const v = sound.volume();
    st.has_sound = v != null;
    var pb: [40]u8 = undefined;
    const text = app.readFile(systemPath(&pb), &common.cfg_buf) orelse "";
    const out = cfgValue(text, "SNDOUTPUT") orelse "auto";
    var out_sel: usize = 0;
    for (outputs, 0..) |o, i| {
        output_items[i] = o.label;
        if (std.ascii.eqlIgnoreCase(o.value, out)) out_sel = i;
    }
    st.output = add(st, .{ .kind = .dropdown, .items = &output_items, .sel = out_sel });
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

fn addInput(id: []const u8, what: []const u8, name: []const u8) void {
    if (input_count == max_inputs) return;
    const r = &input_rows[input_count];
    @memcpy(r.id[0..id.len], id);
    r.id_len = id.len;
    input_items[input_count] = if (name.len == 0) what else std.fmt.bufPrint(&r.label, "{s} ({s})", .{ what, name }) catch what;
    input_count += 1;
}

fn buildRecording(st: *State, now: []const u8) void {
    const v = sound.inputVolume();
    st.has_input = v != null;
    input_count = 0;
    addInput("auto", "Auto: a plugged one, else built-in", "");
    var sel: ?usize = if (std.ascii.eqlIgnoreCase(now, "auto")) 0 else null;
    var i: u32 = 0;
    while (sound.inputInfo(i)) |in| : (i += 1) {
        const id = in.id[0..in.id_len];
        if (std.ascii.eqlIgnoreCase(now, id)) sel = input_count;
        addInput(id, sound.kindName(in.kind), in.name[0..in.name_len]);
    }
    if (sel == null and now.len <= 32) {
        sel = input_count;
        addInput(now, "Not there now", now);
    }
    st.input = add(st, .{ .kind = .dropdown, .items = input_items[0..input_count], .sel = @min(sel orelse 0, input_count - 1) });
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
    const o = st.get(st.output).sel orelse 0;
    e.set("SNDOUTPUT", outputs[o].value);
    if (st.has_input) adminRecording(st, e);
    if (!st.has_sound) return;
    sound.configure(on, rate) catch |err| setNote(st, true, "Mixing: {s}", .{zdos.message(err)});
    sound.setOutput(@enumFromInt(o)) catch |err| setNote(st, true, "Output: {s}", .{zdos.message(err)});
}

fn adminRecording(st: *State, e: *Edits) void {
    const r = &input_rows[st.get(st.input).sel orelse 0];
    const id = r.id[0..r.id_len];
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
