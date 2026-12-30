// Keep the new display settings? Without an answer: no
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");
const uikit = @import("../zdos/ui.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const a = zdos.allocator;

const seconds = 15;
const width = 380;
const pad = 16;
const row_h = Theme.row_height + 4;
const height = pad + 2 * row_h + 14 + Theme.button_height + pad;

const State = struct {
    win: zwin.Window,
    ui: uikit.Ui,
    host: uikit.Host,
    done: *const fn (keep: bool) void,
    until: u64,
    left: u64 = seconds,
    keep: usize = 0,
    revert: usize = 0,
};

var state: ?*State = null;

pub fn owns(id: u32) bool {
    const st = state orelse return false;
    return st.win.id == id;
}

pub fn isOpen() bool {
    return state != null;
}

// false: no window, nothing to wait for
pub fn open(host: uikit.Host, done: *const fn (keep: bool) void) bool {
    const st = a.create(State) catch return false;
    st.* = .{ .win = undefined, .ui = host.newUi(), .host = host, .done = done, .until = zdos.millis() + seconds * 1000 };
    st.win = host.window("Display", width, height) orelse {
        a.destroy(st);
        return false;
    };
    st.ui.window = &st.win;
    state = st;
    var w: uikit.Widget = .{ .kind = .button };
    w.set("Keep changes");
    st.keep = st.ui.add(w);
    // Enter without a look at the screen changes nothing:
    w = .{ .kind = .button, .default = true };
    w.set("Revert");
    st.revert = st.ui.add(w);
    layout(st);
    host.client.show(&st.win, true) catch {};
    paint(st);
    return true;
}

pub fn answer(keep: bool) void {
    const st = state orelse return;
    const done = st.done;
    st.host.client.destroy(&st.win);
    st.ui.deinit();
    a.destroy(st);
    state = null;
    done(keep);
}

pub fn tick() void {
    const st = state orelse return;
    const now = zdos.millis();
    if (now >= st.until) return answer(false);
    const left = (st.until - now + 999) / 1000;
    if (left == st.left) return;
    st.left = left;
    paint(st);
}

fn layout(st: *State) void {
    const s = st.host.scale;
    const W = s.px(width);
    const H = s.px(height);
    st.host.client.move(&st.win, @divFloor(st.host.screen_w - W, 2), @divFloor(st.host.screen_h - H, 2), W, H) catch {};
    const bh = s.px(Theme.button_height);
    const y = H - s.px(pad) - bh;
    const right = W - s.px(pad);
    st.ui.get(st.revert).rect = Rect.xywh(right - s.px(80), y, s.px(80), bh);
    st.ui.get(st.keep).rect = Rect.xywh(right - s.px(88 + 120), y, s.px(120), bh);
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
    const p = s.px(pad);
    var r = Rect.xywh(p, p, all.width() - 2 * p, s.px(row_h));
    st.ui.textMid(&c, f, r, r.left, "Keep these display settings?", t.text);
    r.top += s.px(row_h);
    r.bottom += s.px(row_h);
    var b: [64]u8 = undefined;
    const text = std.fmt.bufPrint(&b, "The old ones return in {d} second{s}.", .{ st.left, if (st.left == 1) "" else "s" }) catch "";
    st.ui.textMid(&c, f, r, r.left, text, t.text_dim);
    st.ui.draw(&c);
    st.host.client.present(&st.win, all) catch {};
}

// The host's look or screen changed
pub fn relayout(host: uikit.Host) void {
    const st = state orelse return;
    st.host = host;
    layout(st);
    paint(st);
}

pub fn event(e: zwin.Event) void {
    const st = state orelse return;
    const K = zwin.EventKind;
    switch (e.kind) {
        K.close => return answer(false),
        K.size => {
            st.host.client.refresh(&st.win) catch {};
            return paint(st);
        },
        else => {},
    }
    switch (st.ui.event(e)) {
        .none, .activate, .header, .changed => {},
        .redraw => paint(st),
        .enter, .escape => answer(false),
        .pressed => |i| answer(i == st.keep),
    }
}
