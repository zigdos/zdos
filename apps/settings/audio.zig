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
const adminOnly = common.adminOnly;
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

pub fn build(st: *State) void {
    const v = sound.volume();
    st.has_sound = v != null;
    st.volume = slider(st, 0, 100, 5, @intCast(v orelse 0));
    st.get(st.volume).enabled = st.has_sound;
    var pb: [40]u8 = undefined;
    const text = app.readFile(systemPath(&pb), &common.cfg_buf) orelse "";
    const now = cfgValue(text, "SOUNDRATE") orelse "first";
    const mixing = !std.ascii.eqlIgnoreCase(cfgValue(text, "MIXER") orelse "true", "false");
    st.mixer = check(st, "Several programs at once (else one at a time)", mixing);
    st.get(st.mixer).enabled = st.admin;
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
    mixerChanged(st);
    const out = cfgValue(text, "SNDOUTPUT") orelse "auto";
    var out_sel: usize = 0;
    for (outputs, 0..) |o, i| {
        output_items[i] = o.label;
        if (std.ascii.eqlIgnoreCase(o.value, out)) out_sel = i;
    }
    st.output = add(st, .{ .kind = .dropdown, .items = &output_items, .sel = out_sel });
    st.get(st.output).enabled = st.admin and st.has_sound;
}

// Without the mixer: no rate to choose
fn mixerChanged(st: *State) void {
    st.get(st.rate).enabled = st.admin and st.get(st.mixer).checked;
}

// A WIDGET OF THE PAGE CHANGED: what follows from it
pub fn react(st: *State, i: usize) void {
    if (i == st.mixer) mixerChanged(st);
}

// THE PAGE'S PLACE: its widgets and texts from y0; its height
pub fn place(st: *State, p: Page, g: Geo, y0: i32) i32 {
    const s = app.s;
    const x0 = g.x0;
    const cw = g.cw;
    const rh = g.rh;
    var y = y0;
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Volume", .bold);
    y += rh;
    st.get(st.volume).rect = Rect.xywh(x0, y, s.px(320), rh);
    st.volume_rect = Rect.xywh(x0 + s.px(336), y, s.px(80), rh);
    y += rh + s.px(4);
    if (!st.has_sound) {
        addText(st, p, Rect.xywh(x0, y, cw, rh), "No sound card", .dim);
        y += rh;
    }
    y += g.gap;
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Mixing", .bold);
    y += rh;
    y = adminOnly(st, p, x0, y, cw, rh);
    st.get(st.mixer).rect = Rect.xywh(x0, y, cw, rh);
    y += rh + g.gap;
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Sample rate of the card", .bold);
    y += rh;
    st.get(st.rate).rect = Rect.xywh(x0, y, s.px(320), g.fh);
    y += g.fh + s.px(4);
    addText(st, p, Rect.xywh(x0, y, cw, rh), "The rate changes when no program plays.", .dim);
    y += rh + g.gap;
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Output", .bold);
    y += rh;
    st.get(st.output).rect = Rect.xywh(x0, y, s.px(320), g.fh);
    y += g.fh + s.px(4);
    return y - y0;
}

// The volume, in percent
pub fn draw(st: *State, pc: *gdi.Canvas, f: *gdi.Font) void {
    if (!st.has_sound) return;
    var b: [16]u8 = undefined;
    st.ui.textMid(pc, f, st.volume_rect, st.volume_rect.left, std.fmt.bufPrint(&b, "{d}%", .{st.get(st.volume).pos}) catch "", app.t.text);
}

// An admin: MIXER=, SOUNDRATE=, and SNDOUTPUT= into SYSTEM.CFG
// and the kernel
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
    if (!st.has_sound) return;
    sound.configure(on, rate) catch |err| setNote(st, true, "Mixing: {s}", .{zdos.message(err)});
    sound.setOutput(@enumFromInt(o)) catch |err| setNote(st, true, "Output: {s}", .{zdos.message(err)});
}

// The volume at once; true: the user's to save
pub fn apply(st: *State) bool {
    const v = st.get(st.volume).pos;
    sound.setVolume(@intCast(v)) catch |err| setNote(st, true, "Volume: {s}", .{zdos.message(err)});
    app.config.volume = @intCast(v);
    return true;
}
