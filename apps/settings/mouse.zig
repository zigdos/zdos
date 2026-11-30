const std = @import("std");
const app = @import("../settings.zig");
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
    const now: i32 = @intCast(app.client.mouseSpeed(0) catch 100);
    st.speed = slider(st, 10, 400, 10, now);
}

// THE PAGE'S PLACE: its widgets and texts from y0; its height
pub fn place(st: *State, p: Page, g: Geo, y0: i32) i32 {
    const s = app.s;
    const x0 = g.x0;
    const cw = g.cw;
    const rh = g.rh;
    var y = y0;
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Speed", .bold);
    y += rh;
    st.get(st.speed).rect = Rect.xywh(x0, y, s.px(320), rh);
    st.speed_rect = Rect.xywh(x0 + s.px(336), y, s.px(80), rh);
    y += rh;
    return y - y0;
}

// The speed, in percent
pub fn draw(st: *State, pc: *gdi.Canvas, f: *gdi.Font) void {
    var b: [16]u8 = undefined;
    st.ui.textMid(pc, f, st.speed_rect, st.speed_rect.left, std.fmt.bufPrint(&b, "{d}%", .{st.get(st.speed).pos}) catch "", app.t.text);
}

// The speed at once; true: the user's to save
pub fn apply(st: *State) bool {
    const v = st.get(st.speed).pos;
    if (app.client.mouseSpeed(@intCast(v))) |_| {} else |_| setNote(st, true, "ZWIN refused the mouse's speed", .{});
    app.config.mouse_speed = @intCast(v);
    return true;
}
