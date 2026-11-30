// A COLOUR CHOOSER for ZDOS's programs: a window of its own, modal
// to the host's; a palette of hues and greys, red, green and blue
// sliders, the #RRGGBB code typed; OK gives the colour (0xRRGGBB).
// One at a time; the host passes the events of its window (owns).
const std = @import("std");
const zdos = @import("zdos.zig");
const gdi = @import("gdi/gdi.zig");
const zwin = @import("zwin.zig");
const uikit = @import("ui.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const a = zdos.allocator;

pub const Done = *const fn (color: u32) void;

const width = 420;
const cols = 12;
const rows = 6;
const cell = 26; // logical
const pad = 16;
const row_h = Theme.row_height + 4;
const height = pad + rows * cell + 14 + 3 * row_h + 8 + @max(Theme.field_height, Theme.button_height) + pad;

const State = struct {
    win: zwin.Window,
    ui: uikit.Ui,
    host: uikit.Host,
    done: Done,
    color: u32,
    sliders: [3]usize = undefined,
    code: usize = 0,
    ok: usize = 0,
    cancel: usize = 0,
    grid: Rect = .{},
    preview: Rect = .{},
    values: [3]Rect = undefined,
    labels: [3]Rect = undefined,
};

var state: ?*State = null;

pub fn owns(id: u32) bool {
    const st = state orelse return false;
    return st.win.id == id;
}

pub fn isOpen() bool {
    return state != null;
}

// "#RRGGBB" or "RRGGBB"
pub fn parse(v: []const u8) ?u32 {
    const hex = if (v.len > 0 and v[0] == '#') v[1..] else v;
    if (hex.len != 6) return null;
    return std.fmt.parseInt(u32, hex, 16) catch null;
}

// Hue 0-359, saturation and value 0-255
pub fn hsv(h: u32, s: u32, v: u32) u32 {
    const sector = h / 60 % 6;
    const f = (h % 60) * 255 / 60;
    const p = v * (255 - s) / 255;
    const q = v * (255 - s * f / 255) / 255;
    const t = v * (255 - s * (255 - f) / 255) / 255;
    const rgb: [3]u32 = switch (sector) {
        0 => .{ v, t, p },
        1 => .{ q, v, p },
        2 => .{ p, v, t },
        3 => .{ p, q, v },
        4 => .{ t, p, v },
        else => .{ v, p, q },
    };
    return rgb[0] << 16 | rgb[1] << 8 | rgb[2];
}

// Row 0 greys, then the hues from pale to dark
fn paletteAt(col: usize, row: usize) u32 {
    if (row == 0) {
        const g: u32 = @intCast(col * 255 / (cols - 1));
        return g << 16 | g << 8 | g;
    }
    const sv = [_][2]u32{ .{ 80, 255 }, .{ 170, 240 }, .{ 255, 220 }, .{ 255, 150 }, .{ 220, 80 } };
    const k = sv[row - 1];
    return hsv(@intCast(col * 30), k[0], k[1]);
}

pub fn open(host: uikit.Host, title: []const u8, initial: u32, done: Done) void {
    close();
    const st = a.create(State) catch return;
    st.* = .{ .win = undefined, .ui = host.newUi(), .host = host, .done = done, .color = initial & 0xFFFFFF };
    st.win = host.window(if (title.len > 0) title else "Colour", width, height) orelse {
        a.destroy(st);
        return;
    };
    st.ui.window = &st.win;
    state = st;
    for (&st.sliders) |*w| w.* = st.ui.add(.{ .kind = .slider, .min = 0, .max = 255, .step = 1 });
    st.code = st.ui.add(.{ .kind = .field });
    var w: uikit.Widget = .{ .kind = .button, .default = true };
    w.set("OK");
    st.ok = st.ui.add(w);
    w = .{ .kind = .button };
    w.set("Cancel");
    st.cancel = st.ui.add(w);
    setColor(st, st.color, true);
    layout(st);
    host.client.show(&st.win, true) catch {};
    paint(st);
}

pub fn close() void {
    const st = state orelse return;
    st.host.client.destroy(&st.win);
    st.ui.deinit();
    a.destroy(st);
    state = null;
}

// The sliders (and the code, unless it is being typed) to color
fn setColor(st: *State, color: u32, code: bool) void {
    st.color = color;
    for (st.sliders, 0..) |i, k| st.ui.get(i).pos = @intCast(color >> @intCast(16 - 8 * k) & 0xFF);
    if (code) {
        var b: [8]u8 = undefined;
        st.ui.get(st.code).set(std.fmt.bufPrint(&b, "#{X:0>6}", .{color}) catch "");
    }
}

fn layout(st: *State) void {
    const s = st.host.scale;
    st.host.resize(&st.win, width, height);
    const W = s.px(width);
    const p = s.px(pad);
    const rh = s.px(row_h);
    st.grid = Rect.xywh(p, p, s.px(cell) * cols, s.px(cell) * rows);
    var y = st.grid.bottom + s.px(14);
    for (st.sliders, 0..) |i, k| {
        st.labels[k] = Rect.xywh(p, y, s.px(54), rh);
        st.ui.get(i).rect = Rect.xywh(p + s.px(58), y, s.px(230), rh);
        st.values[k] = Rect.xywh(p + s.px(296), y, s.px(40), rh);
        y += rh;
    }
    st.preview = Rect.xywh(W - p - s.px(56), st.grid.bottom + s.px(14), s.px(56), s.px(56));
    y += s.px(8);
    const fh = s.px(Theme.field_height);
    st.ui.get(st.code).rect = Rect.xywh(p, y, s.px(110), fh);
    const bw = s.px(75);
    const bh = s.px(Theme.button_height);
    st.ui.get(st.cancel).rect = Rect.xywh(W - p - bw, y, bw, bh);
    st.ui.get(st.ok).rect = Rect.xywh(W - p - 2 * bw - s.px(8), y, bw, bh);
}

fn cellRect(st: *State, col: usize, row: usize) Rect {
    const c = st.host.scale.px(cell);
    return Rect.xywh(st.grid.left + @as(i32, @intCast(col)) * c, st.grid.top + @as(i32, @intCast(row)) * c, c, c);
}

fn paint(st: *State) void {
    const t = st.host.theme;
    const s = st.host.scale;
    st.ui.t = t;
    st.ui.s = s;
    var c = gdi.Canvas.init(&st.win.surface, null);
    const all = st.win.surface.bounds();
    c.fill(all, t.background);
    const f = st.host.font() orelse return;
    const rad: f32 = @floatFromInt(s.px(3));
    for (0..rows) |row| {
        for (0..cols) |col| {
            const r = cellRect(st, col, row).inset(s.px(2));
            const v = paletteAt(col, row);
            c.fillRound(r, rad, v);
            if (v == st.color) c.frameRound(r.inset(-s.px(2)), rad, @floatFromInt(s.line(2)), t.focus);
        }
    }
    for ([_][]const u8{ "Red", "Green", "Blue" }, 0..) |name, k| {
        st.ui.textMid(&c, f, st.labels[k], st.labels[k].left, name, t.text);
        var b: [8]u8 = undefined;
        st.ui.textMid(&c, f, st.values[k], st.values[k].left, std.fmt.bufPrint(&b, "{d}", .{st.ui.get(st.sliders[k]).pos}) catch "", t.text);
    }
    c.fillRound(st.preview, rad, st.color);
    c.frameRound(st.preview, rad, @floatFromInt(s.line(1)), t.border);
    st.ui.draw(&c);
    st.host.client.present(&st.win, all) catch {};
}

// The host's look changed (theme, scale)
pub fn relayout(host: uikit.Host) void {
    const st = state orelse return;
    st.host = host;
    layout(st);
    paint(st);
}

fn finish(st: *State, ok: bool) void {
    const done = st.done;
    const color = st.color;
    close();
    if (ok) done(color);
}

pub fn event(e: zwin.Event) void {
    const st = state orelse return;
    const K = zwin.EventKind;
    switch (e.kind) {
        K.close => return close(),
        K.size => {
            st.host.client.refresh(&st.win) catch {};
            return paint(st);
        },
        K.button_down => if (e.a == 1 and st.grid.contains(e.x, e.y)) {
            const c = st.host.scale.px(cell);
            const col: usize = @intCast(@divFloor(e.x - st.grid.left, c));
            const row: usize = @intCast(@divFloor(e.y - st.grid.top, c));
            setColor(st, paletteAt(@min(col, cols - 1), @min(row, rows - 1)), true);
            return paint(st);
        },
        else => {},
    }
    switch (st.ui.event(e)) {
        .none, .activate, .header => {},
        .redraw => paint(st),
        .enter => finish(st, true),
        .escape => finish(st, false),
        .changed => |i| {
            if (i == st.code) {
                if (parse(std.mem.trim(u8, st.ui.get(st.code).value(), " "))) |v| setColor(st, v, false);
            } else {
                var v: u32 = 0;
                for (st.sliders) |si| v = v << 8 | @as(u32, @intCast(st.ui.get(si).pos));
                setColor(st, v, true);
            }
            paint(st);
        },
        .pressed => |i| {
            if (i == st.ok) return finish(st, true);
            if (i == st.cancel) return finish(st, false);
            paint(st);
        },
    }
}
