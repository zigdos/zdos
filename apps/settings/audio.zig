const std = @import("std");
const app = @import("../settings.zig");
const zdos = @import("../zdos/zdos.zig");
const sound = @import("../zdos/sound.zig");
const gdi = @import("../zdos/gdi/gdi.zig");

const Rect = gdi.Rect;
const common = @import("common.zig");
const Geo = common.Geo;
const Page = common.Page;
const State = common.State;
const addText = common.addText;
const setNote = common.setNote;
const slider = common.slider;

pub fn build(st: *State) void {
    const v = sound.volume();
    st.has_sound = v != null;
    st.volume = slider(st, 0, 100, 5, @intCast(v orelse 0));
    st.get(st.volume).enabled = st.has_sound;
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
    return y - y0;
}

// The volume, in percent
pub fn draw(st: *State, pc: *gdi.Canvas, f: *gdi.Font) void {
    if (!st.has_sound) return;
    var b: [16]u8 = undefined;
    st.ui.textMid(pc, f, st.volume_rect, st.volume_rect.left, std.fmt.bufPrint(&b, "{d}%", .{st.get(st.volume).pos}) catch "", app.t.text);
}

// The volume at once; true: the user's to save
pub fn apply(st: *State) bool {
    const v = st.get(st.volume).pos;
    sound.setVolume(@intCast(v)) catch |err| setNote(st, true, "Volume: {s}", .{zdos.message(err)});
    app.config.volume = @intCast(v);
    return true;
}
