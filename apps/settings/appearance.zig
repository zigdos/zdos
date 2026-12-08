const std = @import("std");
const app = @import("../settings.zig");
const gdi = @import("../zdos/gdi/gdi.zig");

const Rect = gdi.Rect;
const common = @import("common.zig");
const Edits = common.Edits;
const Geo = common.Geo;
const Page = common.Page;
const State = common.State;
const addText = common.addText;
const radio = common.radio;
const setNote = common.setNote;

// APPEARANCE: the theme, the scale, the panel's place

pub fn build(st: *State) void {
    for ([_][]const u8{ "Dark", "Light" }, 0..) |name, i| {
        st.themes[i] = radio(st, 1, name, (i == 1) == app.config.light);
    }
    for (gdi.dpis, 0..) |dpi, i| {
        var b: [16]u8 = undefined;
        st.scales[i] = radio(st, 2, std.fmt.bufPrint(&b, "{d}%", .{(dpi * 100 + 48) / 96}) catch "", dpi == app.s.dpi);
    }
    for ([_][]const u8{ "Bottom", "Top" }, 0..) |name, i| {
        st.places[i] = radio(st, 3, name, (i == 1) == app.config.panel_top);
    }
}

pub fn top_of(st: *State) bool {
    return st.get(st.places[1]).checked;
}

pub fn applyAppearance(st: *State) void {
    const light = st.get(st.themes[1]).checked;
    var dpi = app.s.dpi;
    for (st.scales[0..], gdi.dpis) |ri, d| {
        if (st.get(ri).checked) dpi = d;
    }
    app.config.panel_top = top_of(st);
    if (app.setLook(light, dpi)) |err| setNote(st, true, "{s}", .{err});
}

// THE PAGE'S PLACE: its widgets and texts from y0; its height
pub fn place(st: *State, p: Page, g: Geo, y0: i32) i32 {
    const s = app.s;
    const x0 = g.x0;
    const cw = g.cw;
    const rh = g.rh;
    const gap = g.gap;
    var y = y0;
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Theme", .bold);
    y += rh;
    for (st.themes, 0..) |ri, i| st.get(ri).rect = Rect.xywh(x0 + @as(i32, @intCast(i)) * s.px(110), y, s.px(104), rh);
    y += rh + gap;
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Scale", .bold);
    y += rh;
    for (st.scales[0..], 0..) |ri, i| {
        const col: i32 = @intCast(i % 3);
        const row: i32 = @intCast(i / 3);
        st.get(ri).rect = Rect.xywh(x0 + col * s.px(110), y + row * rh, s.px(104), rh);
    }
    y += @as(i32, @intCast((st.scales.len + 2) / 3)) * rh + gap;
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Panel", .bold);
    y += rh;
    for (st.places[0..], 0..) |ri, i| st.get(ri).rect = Rect.xywh(x0 + @as(i32, @intCast(i)) * s.px(110), y, s.px(104), rh);
    y += rh;
    return y - y0;
}

// An admin's scale: the logon screen's too (GUISCALE, the default
// for users without their own)
pub fn adminScale(st: *State, e: *Edits) void {
    for (st.scales[0..], gdi.dpis) |ri, dpi| {
        if (!st.get(ri).checked) continue;
        e.section = "Display";
        e.set("GUISCALE", std.fmt.bufPrint(&common.scale_buf, "{d:.2}", .{@as(f32, @floatFromInt(dpi)) / 96}) catch null);
    }
}
