// A FORM DIALOG: rows of labelled fields (sliders with their number,
// spins, check boxes, dropdowns, a field, a text, color swatches,
// notes: a line of words), a row holding several when they're
// beside the one before; OK and Cancel (or OK alone); modal to the
// host's window, one at a time. Each change is told (a live
// preview), the end too.
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");
const uikit = @import("../zdos/ui.zig");
const colordialog = @import("../zdos/colordialog.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const a = zdos.allocator;

pub const Kind = enum { slider, spin, check, dropdown, field, text, color, note };

pub const Field = struct {
    kind: Kind,
    label: []const u8,
    min: i32 = 0,
    max: i32 = 100,
    value: i32 = 0, // a color's: 0xAARRGGBB as bits
    items: []const []const u8 = &.{},
    text: []const u8 = "",
    // in the row of the field before (checks and colors)
    beside: bool = false,
};

pub const max_fields = 24;

pub const Form = struct {
    fields: [max_fields]Field = undefined,
    count: usize = 0,
    widgets: [max_fields]?usize = undefined, // notes and colors: none
    ui: *uikit.Ui = undefined,

    pub fn value(f: *const Form, i: usize) i32 {
        const w = f.ui.get(f.widgets[i] orelse return f.fields[i].value);
        return switch (f.fields[i].kind) {
            .slider, .spin => w.pos,
            .check => @intFromBool(w.checked),
            .dropdown => @intCast(w.sel orelse 0),
            .color => f.fields[i].value,
            .field, .text, .note => 0,
        };
    }

    pub fn color(f: *const Form, i: usize) u32 {
        return @bitCast(f.fields[i].value);
    }

    pub fn text(f: *const Form, i: usize) []const u8 {
        const w = f.ui.get(f.widgets[i] orelse return "");
        return if (f.fields[i].kind == .text) w.body.items else w.value();
    }
};

pub const Changed = *const fn (form: *const Form) void;
pub const Done = *const fn (ok: bool, form: *const Form) void;

const pad = 14;
const label_w = 110;
const value_w = 44;
const swatch_w = 48;
const width = 460;

const State = struct {
    win: zwin.Window,
    ui: uikit.Ui,
    host: uikit.Host,
    form: Form = .{},
    changed: ?Changed,
    done: Done,
    ok_only: bool = false,
    // a question that can lose work: Cancel the default (Enter)
    cancel_default: bool = false,
    ok: usize = 0,
    cancel: ?usize = null,
    labels: [max_fields]Rect = undefined,
    values: [max_fields]Rect = undefined,
    swatches: [max_fields]Rect = undefined,
    height: i32 = 0,
    picking: ?usize = null, // the color being chosen
};

var state: ?*State = null;

pub fn owns(id: u32) bool {
    const st = state orelse return colordialog.owns(id);
    return st.win.id == id or colordialog.owns(id);
}

pub fn isOpen() bool {
    return state != null;
}

// The open dialog's form (its values as they are now)
pub fn current() ?*const Form {
    const st = state orelse return null;
    return &st.form;
}

fn rowHeight(k: Kind) i32 {
    return switch (k) {
        .text => 90,
        .slider => Theme.row_height + 4,
        .note => Theme.row_height,
        else => Theme.field_height,
    };
}

// The rows: their first fields' indexes, the end last
fn rows(fields: []const Field, out: *[max_fields + 1]usize) []const usize {
    var n: usize = 0;
    for (fields, 0..) |f, i| {
        if (i == 0 or !f.beside) {
            out[n] = i;
            n += 1;
        }
    }
    out[n] = fields.len;
    return out[0 .. n + 1];
}

// A message: its lines, OK alone
pub fn message(host: uikit.Host, title: []const u8, lines: []const []const u8) void {
    var fields: [max_fields]Field = undefined;
    const n = @min(lines.len, max_fields);
    for (lines[0..n], 0..) |l, i| fields[i] = .{ .kind = .note, .label = l };
    openWith(host, title, fields[0..n], null, ignore, true);
}

fn ignore(_: bool, _: *const Form) void {}

// A question whose yes loses work: its lines, the yes button's label
// and Cancel, Cancel the default (Enter, Esc); done(true) for yes
pub fn ask(host: uikit.Host, title: []const u8, lines: []const []const u8, yes: []const u8, done: Done) void {
    var fields: [max_fields]Field = undefined;
    const n = @min(lines.len, max_fields);
    for (lines[0..n], 0..) |l, i| fields[i] = .{ .kind = .note, .label = l };
    openWith(host, title, fields[0..n], null, done, false);
    const st = state orelse return;
    st.cancel_default = true;
    const c = st.cancel orelse return;
    st.ui.get(st.ok).set(yes);
    st.ui.get(st.ok).default = false;
    st.ui.get(c).default = true;
    st.ui.setFocus(c);
    paint(st);
}

pub fn open(host: uikit.Host, title: []const u8, fields: []const Field, changed: ?Changed, done: Done) void {
    openWith(host, title, fields, changed, done, false);
}

fn openWith(host: uikit.Host, title: []const u8, fields_in: []const Field, changed: ?Changed, done: Done, ok_only: bool) void {
    close();
    const fields = fields_in[0..@min(fields_in.len, max_fields)];
    const st = a.create(State) catch return;
    st.* = .{ .win = undefined, .ui = host.newUi(), .host = host, .changed = changed, .done = done, .ok_only = ok_only };
    var rb: [max_fields + 1]usize = undefined;
    const rs = rows(fields, &rb);
    var h: i32 = pad;
    for (rs[0 .. rs.len - 1], rs[1..]) |r0, r1| {
        var rh: i32 = 0;
        for (fields[r0..r1]) |f| rh = @max(rh, rowHeight(f.kind));
        h += rh + Theme.gap;
    }
    h += Theme.button_height + pad + 4;
    st.height = h;
    st.win = host.window(title, width, h) orelse {
        a.destroy(st);
        return;
    };
    st.ui.window = &st.win;
    state = st;
    st.form.count = fields.len;
    st.form.ui = &st.ui;
    for (fields, 0..) |f, i| {
        st.form.fields[i] = f;
        var w: uikit.Widget = switch (f.kind) {
            .slider => .{ .kind = .slider, .min = f.min, .max = f.max, .pos = std.math.clamp(f.value, f.min, f.max) },
            .spin => .{ .kind = .spin, .min = f.min, .max = f.max },
            .check => .{ .kind = .check, .checked = f.value != 0 },
            .dropdown => .{ .kind = .dropdown, .items = f.items, .sel = @intCast(std.math.clamp(f.value, 0, @as(i32, @intCast(@max(1, f.items.len))) - 1)) },
            .field => .{ .kind = .field },
            .text => .{ .kind = .text },
            // drawn here, after the widgets (nothing over them):
            .color, .note => {
                st.form.widgets[i] = null;
                continue;
            },
        };
        if (f.kind == .check) w.set(f.label);
        if (f.kind == .field) w.set(f.text);
        const wi = st.ui.add(w);
        st.form.widgets[i] = wi;
        const added = st.ui.get(wi);
        if (f.kind == .spin) added.setNumber(f.value);
        if (f.kind == .text) added.body.appendSlice(a, f.text) catch {};
    }
    var w: uikit.Widget = .{ .kind = .button, .default = true };
    w.set("OK");
    st.ok = st.ui.add(w);
    if (!ok_only) {
        w = .{ .kind = .button };
        w.set("Cancel");
        st.cancel = st.ui.add(w);
    }
    layout(st);
    // the first field with a widget focused:
    var focus = st.ok;
    for (st.form.widgets[0..st.form.count]) |wi| {
        if (wi) |x| {
            focus = x;
            break;
        }
    }
    st.ui.setFocus(focus);
    host.client.show(&st.win, true) catch {};
    paint(st);
}

pub fn close() void {
    colordialog.close();
    const st = state orelse return;
    st.host.client.destroy(&st.win);
    st.ui.deinit();
    a.destroy(st);
    state = null;
}

fn layout(st: *State) void {
    const s = st.host.scale;
    st.host.resize(&st.win, width, st.height);
    const W = s.px(width);
    const p = s.px(pad);
    const fields = st.form.fields[0..st.form.count];
    var rb: [max_fields + 1]usize = undefined;
    const rs = rows(fields, &rb);
    var y = p;
    for (rs[0 .. rs.len - 1], rs[1..]) |r0, r1| {
        var rh: i32 = 0;
        for (fields[r0..r1]) |f| rh = @max(rh, s.px(rowHeight(f.kind)));
        const n: i32 = @intCast(r1 - r0);
        const cw = @divFloor(W - 2 * p - (n - 1) * s.px(Theme.gap), n);
        for (fields[r0..r1], r0..) |f, i| {
            const k: i32 = @intCast(i - r0);
            const cell = Rect.xywh(p + k * (cw + s.px(Theme.gap)), y, cw, rh);
            const h = s.px(rowHeight(f.kind));
            // a row of one: its label in the left column, the control
            // after it; several: each in a cell of its own
            const lw = if (n == 1) s.px(label_w) else @min(s.px(label_w), cw - s.px(swatch_w) - s.px(6));
            st.labels[i] = Rect.xywh(cell.left, y, lw, @min(h, s.px(Theme.field_height)));
            const x = cell.left + lw;
            const wr = switch (f.kind) {
                .slider => Rect.xywh(x, y, cell.right - x - s.px(value_w), h),
                .spin => Rect.xywh(x, y, s.px(90), h),
                .check, .note => Rect.xywh(cell.left, y, cell.width(), h),
                .color => Rect.xywh(x, y + s.px(2), s.px(swatch_w), h - s.px(4)),
                else => Rect.xywh(x, y, cell.right - x, h),
            };
            if (st.form.widgets[i]) |wi| st.ui.get(wi).rect = wr;
            st.values[i] = Rect.xywh(cell.right - s.px(value_w) + s.px(6), y, s.px(value_w), h);
            st.swatches[i] = wr;
        }
        y += rh + s.px(Theme.gap);
    }
    y += s.px(4);
    const bw = s.px(75);
    const bh = s.px(Theme.button_height);
    if (st.cancel) |c| {
        st.ui.get(c).rect = Rect.xywh(W - p - bw, y, bw, bh);
        st.ui.get(st.ok).rect = Rect.xywh(W - p - 2 * bw - s.px(8), y, bw, bh);
    } else st.ui.get(st.ok).rect = Rect.xywh(W - p - bw, y, bw, bh);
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
    st.ui.draw(&c);
    for (st.form.fields[0..st.form.count], 0..) |fd, i| {
        switch (fd.kind) {
            .note => st.ui.textMid(&c, f, st.swatches[i], st.swatches[i].left, fd.label, t.text),
            .check => {},
            else => st.ui.textMid(&c, f, st.labels[i], st.labels[i].left, fd.label, t.text),
        }
        if (fd.kind == .slider) {
            var b: [12]u8 = undefined;
            const w = st.form.widgets[i] orelse continue;
            st.ui.textMid(&c, f, st.values[i], st.values[i].left, std.fmt.bufPrint(&b, "{d}", .{st.ui.get(w).pos}) catch "", t.text);
        }
        if (fd.kind == .color) {
            const r = st.swatches[i];
            const rad: f32 = @floatFromInt(s.px(3));
            c.fillRound(r, rad, @as(u32, @bitCast(fd.value)) & 0xFFFFFF);
            c.frameRound(r, rad, @floatFromInt(s.line(1)), t.border);
        }
    }
    st.ui.drawOverlays(&c);
    st.host.client.present(&st.win, all) catch {};
}

fn finish(st: *State, ok: bool) void {
    const done = st.done;
    // the values read before the window goes:
    done(ok, &st.form);
    close();
}

fn colorChosen(rgb: u32) void {
    const st = state orelse return;
    const i = st.picking orelse return;
    st.picking = null;
    st.form.fields[i].value = @bitCast(0xFF000000 | rgb);
    if (st.changed) |ch| ch(&st.form);
    paint(st);
}

pub fn event(e: zwin.Event) void {
    if (colordialog.owns(e.window)) return colordialog.event(e);
    const st = state orelse return;
    if (e.window != st.win.id) return;
    const K = zwin.EventKind;
    switch (e.kind) {
        K.close => return finish(st, false),
        K.size => {
            st.host.client.refresh(&st.win) catch {};
            return paint(st);
        },
        K.button_down => if (e.a == 1) {
            for (st.form.fields[0..st.form.count], 0..) |fd, i| {
                if (fd.kind == .color and st.swatches[i].contains(e.x, e.y)) {
                    st.picking = i;
                    var host = st.host;
                    host.owner = st.win.id;
                    colordialog.open(host, fd.label, @as(u32, @bitCast(fd.value)) & 0xFFFFFF, colorChosen);
                    return;
                }
            }
        },
        else => {},
    }
    switch (st.ui.event(e)) {
        .none, .activate, .header => {},
        .redraw => paint(st),
        .enter => finish(st, !st.cancel_default),
        .escape => finish(st, st.ok_only),
        .changed => {
            if (st.changed) |ch| ch(&st.form);
            paint(st);
        },
        .pressed => |i| {
            if (i == st.ok) return finish(st, true);
            if (st.cancel) |c| if (i == c) return finish(st, false);
            if (st.changed) |ch| ch(&st.form);
            paint(st);
        },
    }
}

pub fn tick(now: u64) void {
    const st = state orelse return;
    if (st.ui.tick(now)) paint(st);
}
