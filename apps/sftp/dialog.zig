// Small windows: questions, prompts, a server's form, properties
const std = @import("std");
const app = @import("../sftp.zig");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");
const uikit = @import("../zdos/ui.zig");
const filedialog = @import("../zdos/filedialog.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const a = app.a;

pub const none = std.math.maxInt(usize);
const max_rows = 8;
const max_pairs = 28;
const max_buttons = 4;
const label_w = 96; // a form's labels, logical

// done: the button pressed (its place in the list), null when
// closed or Esc
pub const Done = *const fn (d: *Dialog, button: ?usize) void;

const Row = struct { label: [40]u8 = undefined, len: usize = 0, field: usize = none };
const Pair = struct { label: [40]u8 = undefined, label_len: usize = 0, value: [200]u8 = undefined, value_len: usize = 0 };

pub const Dialog = struct {
    win: zwin.Window,
    ui: uikit.Ui,
    width: i32, // logical
    message: [700]u8 = undefined,
    message_len: usize = 0,
    rows: [max_rows]Row = undefined,
    row_count: usize = 0,
    pairs: [max_pairs]Pair = undefined,
    pair_count: usize = 0,
    buttons: [max_buttons]usize = undefined,
    button_count: usize = 0,
    check: usize = none,
    browse: usize = none, // beside the field of browse_row
    browse_row: usize = 0,
    tag: usize = 0, // the caller's
    done: ?Done = null,

    pub fn field(d: *Dialog, row: usize) []const u8 {
        return std.mem.trim(u8, d.ui.get(d.rows[row].field).value(), " ");
    }

    pub fn checked(d: *Dialog) bool {
        return d.check != none and d.ui.get(d.check).checked;
    }

    pub fn addRow(d: *Dialog, label: []const u8, value: []const u8, password: bool) void {
        if (d.row_count == max_rows) return;
        var r: Row = .{};
        r.len = @min(label.len, r.label.len);
        @memcpy(r.label[0..r.len], label[0..r.len]);
        var f: uikit.Widget = .{ .kind = .field, .password = password };
        f.set(value);
        r.field = d.ui.add(f);
        d.rows[d.row_count] = r;
        d.row_count += 1;
    }

    pub fn addPair(d: *Dialog, label: []const u8, value: []const u8) void {
        if (d.pair_count == max_pairs) return;
        var p: Pair = .{};
        p.label_len = @min(label.len, p.label.len);
        @memcpy(p.label[0..p.label_len], label[0..p.label_len]);
        p.value_len = @min(value.len, p.value.len);
        @memcpy(p.value[0..p.value_len], value[0..p.value_len]);
        d.pairs[d.pair_count] = p;
        d.pair_count += 1;
    }

    pub fn addButton(d: *Dialog, label: []const u8) void {
        if (d.button_count == max_buttons) return;
        var w: uikit.Widget = .{ .kind = .button, .default = d.button_count == 0 };
        w.set(label);
        d.buttons[d.button_count] = d.ui.add(w);
        d.button_count += 1;
    }

    pub fn addCheck(d: *Dialog, label: []const u8) void {
        var w: uikit.Widget = .{ .kind = .check };
        w.set(label);
        d.check = d.ui.add(w);
    }

    // A Browse... button after the field of row (a key file)
    pub fn addBrowse(d: *Dialog, row: usize) void {
        var w: uikit.Widget = .{ .kind = .button };
        w.set("Browse...");
        d.browse = d.ui.add(w);
        d.browse_row = row;
    }

    fn setMessage(d: *Dialog, text: []const u8) void {
        d.message_len = @min(text.len, d.message.len);
        @memcpy(d.message[0..d.message_len], text[0..d.message_len]);
    }
};

var dialogs: std.ArrayListUnmanaged(*Dialog) = .empty;

pub fn owns(id: u32) ?*Dialog {
    for (dialogs.items) |d| {
        if (d.win.id == id) return d;
    }
    return null;
}

// A dialog over the main window (modal: it waits for this one)
pub fn new(title: []const u8, width: i32, message: []const u8, modal: bool, done: ?Done) ?*Dialog {
    const d = a.create(Dialog) catch return null;
    d.* = .{ .win = undefined, .ui = .{ .fonts = &app.fonts, .t = app.t, .s = app.s, .clipboard = &app.client }, .width = width, .done = done };
    d.setMessage(message);
    const s = app.s;
    d.win = app.client.create(title, @divFloor(app.info.width - s.px(width), 2), @divFloor(app.info.height - s.px(200), 2), s.px(width), s.px(120), zwin.Flag.fixed | zwin.Flag.no_minimize | zwin.Flag.no_maximize | zwin.Flag.hidden) catch {
        a.destroy(d);
        return null;
    };
    d.ui.window = &d.win;
    if (app.owner != 0) app.client.setOwner(&d.win, app.owner, modal) catch {};
    dialogs.append(a, d) catch {};
    return d;
}

// Shown at its size, centred; the focus on its first field, else
// its first button
pub fn show(d: *Dialog) void {
    if (d.row_count > 0) {
        d.ui.setFocus(d.rows[0].field);
        d.ui.get(d.rows[0].field).selectAll();
    } else if (d.button_count > 0) d.ui.setFocus(d.buttons[0]);
    layout(d);
    app.client.show(&d.win, true) catch {};
    app.client.activate(&d.win) catch {};
    paint(d);
}

pub fn close(d: *Dialog) void {
    if (filedialog.isOpen() and browse_for == d) filedialog.close();
    if (browse_for == d) browse_for = null;
    app.client.destroy(&d.win);
    for (dialogs.items, 0..) |x, i| if (x == d) {
        _ = dialogs.swapRemove(i);
        break;
    };
    d.ui.deinit();
    a.destroy(d);
}

pub fn closeAll() void {
    while (dialogs.items.len > 0) {
        const d = dialogs.items[0];
        if (d.done) |f| f(d, null);
        close(d);
    }
}

// SHORTHANDS

pub fn info(title: []const u8, message: []const u8) void {
    const d = new(title, 420, message, false, null) orelse return;
    d.addButton("OK");
    show(d);
}

// "label\tvalue" lines as pairs
pub fn pairs(title: []const u8, text: []const u8) void {
    const d = new(title, 420, "", false, null) orelse return;
    var it = std.mem.tokenizeScalar(u8, text, '\n');
    while (it.next()) |line| {
        const tab = std.mem.indexOfScalar(u8, line, '\t') orelse line.len;
        d.addPair(line[0..tab], if (tab < line.len) line[tab + 1 ..] else "");
    }
    d.addButton("OK");
    show(d);
}

pub fn confirm(title: []const u8, message: []const u8, ok_label: []const u8, tag: usize, done: Done) void {
    const d = new(title, 400, message, true, done) orelse return;
    d.tag = tag;
    d.addButton(ok_label);
    d.addButton("Cancel");
    show(d);
}

// One field (the name without its extension selected, as Windows)
pub fn prompt(title: []const u8, label: []const u8, initial: []const u8, ok_label: []const u8, tag: usize, done: Done) ?*Dialog {
    const d = new(title, 400, label, true, done) orelse return null;
    d.tag = tag;
    d.addRow("", initial, false);
    d.addButton(ok_label);
    d.addButton("Cancel");
    show(d);
    const f = d.ui.get(d.rows[0].field);
    f.anchor = 0;
    f.caret = if (std.mem.lastIndexOfScalar(u8, initial, '.')) |k| (if (k > 0) k else initial.len) else initial.len;
    paint(d);
    return d;
}

pub fn relayoutAll() void {
    for (dialogs.items) |d| {
        d.ui.s = app.s;
        d.ui.t = app.t;
        layout(d);
        paint(d);
    }
}

// The carets blink
pub fn tick() void {
    for (dialogs.items) |d| {
        const fi = d.ui.focus orelse continue;
        if (d.ui.get(fi).kind != .field) continue;
        d.ui.blink = !d.ui.blink;
        paintIn(d, d.ui.caretArea());
    }
}

// LAYOUT: the message, the form's rows, the pairs, the check box and
// the buttons, the window as tall as they need

const Lines = struct {
    at: [16][2]usize = undefined, // start, end in the message
    n: usize = 0,
};

// The message cut into lines that fit width (at its own line ends
// too)
fn wrap(d: *Dialog, f: *gdi.Font, width: i32) Lines {
    var out: Lines = .{};
    const text = d.message[0..d.message_len];
    var start: usize = 0;
    while (start < text.len and out.n < out.at.len) {
        const nl = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len;
        var end = nl;
        // as many words as fit:
        while (f.measure(text[start..end]) > width) {
            const sp = std.mem.lastIndexOfScalar(u8, text[start..end], ' ') orelse break;
            if (sp == 0) break;
            end = start + sp;
        }
        if (end == start) end = nl;
        out.at[out.n] = .{ start, end };
        out.n += 1;
        start = end;
        while (start < text.len and (text[start] == ' ' or text[start] == '\n')) {
            const was_nl = text[start] == '\n';
            start += 1;
            if (was_nl) break;
        }
    }
    return out;
}

fn layout(d: *Dialog) void {
    const s = app.s;
    const W = s.px(d.width);
    const pad = s.px(18);
    const bh = s.px(Theme.button_height);
    const rh = s.px(Theme.row_height + 4);
    var y = pad;
    if (d.message_len > 0) if (app.ui()) |f| {
        y += @as(i32, @intCast(wrap(d, f, W - 2 * pad).n)) * rh + s.px(6);
    };
    for (d.rows[0..d.row_count], 0..) |r, i| {
        const left = if (r.len > 0) pad + s.px(label_w) else pad;
        var right = W - pad;
        if (d.browse != none and d.browse_row == i) {
            const bw = s.px(80);
            d.ui.get(d.browse).rect = Rect.xywh(right - bw, y, bw, bh);
            right -= bw + s.px(6);
        }
        d.ui.get(r.field).rect = .{ .left = left, .top = y, .right = right, .bottom = y + s.px(Theme.field_height) };
        y += s.px(Theme.field_height) + s.px(8);
    }
    if (d.pair_count > 0) y += @as(i32, @intCast(d.pair_count)) * rh + s.px(8);
    if (d.check != none) {
        d.ui.get(d.check).rect = Rect.xywh(pad, y, W - 2 * pad, s.px(Theme.row_height));
        y += s.px(Theme.row_height) + s.px(8);
    }
    y += s.px(6);
    // the buttons, at the right, in their order:
    var total: i32 = 0;
    const bw = s.px(84);
    total = @as(i32, @intCast(d.button_count)) * (bw + s.px(8)) - s.px(8);
    var x = W - pad - total;
    for (d.buttons[0..d.button_count]) |bi| {
        d.ui.get(bi).rect = Rect.xywh(x, y, bw, bh);
        x += bw + s.px(8);
    }
    const h = y + bh + pad;
    if (d.win.surface.height != h or d.win.surface.width != W) {
        app.client.move(&d.win, @divFloor(app.info.width - W, 2), @divFloor(app.info.height - h, 2), W, h) catch {};
    }
}

fn paint(d: *Dialog) void {
    paintIn(d, null);
}

fn paintIn(d: *Dialog, part: ?Rect) void {
    const t = app.t;
    const s = app.s;
    d.ui.t = t;
    d.ui.s = s;
    var only = gdi.Region.init(a);
    defer only.deinit();
    if (part) |r| only.set(r) catch return;
    var c = gdi.Canvas.init(&d.win.surface, if (part != null) &only else null);
    const all = d.win.surface.bounds();
    c.fill(all, t.background);
    const f = app.ui() orelse return;
    const pad = s.px(18);
    const rh = s.px(Theme.row_height + 4);
    var y = pad;
    if (d.message_len > 0) {
        const lines = wrap(d, f, all.width() - 2 * pad);
        for (lines.at[0..lines.n]) |l| {
            app.textIn(&c, f, Rect.xywh(pad, y, all.width() - 2 * pad, rh), pad, d.message[l[0]..l[1]], t.text);
            y += rh;
        }
    }
    for (d.rows[0..d.row_count]) |r| {
        if (r.len > 0) {
            const fr = d.ui.get(r.field).rect;
            app.textIn(&c, f, .{ .left = pad, .top = fr.top, .right = fr.left - s.px(6), .bottom = fr.bottom }, pad, r.label[0..r.len], t.text);
        }
    }
    if (d.row_count > 0) y = d.ui.get(d.rows[d.row_count - 1].field).rect.bottom + s.px(8);
    for (d.pairs[0..d.pair_count]) |p| {
        const r = Rect.xywh(pad, y, all.width() - 2 * pad, rh);
        app.textIn(&c, f, .{ .left = r.left, .top = r.top, .right = pad + s.px(106), .bottom = r.bottom }, pad, p.label[0..p.label_len], t.text_dim);
        app.textIn(&c, f, r, pad + s.px(110), p.value[0..p.value_len], t.text);
        y += rh;
    }
    d.ui.draw(&c);
    app.client.present(&d.win, if (part) |r| r.intersect(all) else all) catch {};
}

pub fn event(d: *Dialog, e: zwin.Event) void {
    const K = zwin.EventKind;
    switch (e.kind) {
        K.close => return finish(d, null),
        K.size => {
            app.client.refresh(&d.win) catch {};
            return paint(d);
        },
        else => {},
    }
    switch (d.ui.event(e)) {
        .none, .activate, .header => {},
        .redraw => if (d.ui.takeHover()) |r| paintIn(d, r) else paint(d),
        .changed => paint(d),
        .enter => {
            // a focused button: that one, else the first:
            if (d.ui.focus) |fi| for (d.buttons[0..d.button_count], 0..) |bi, k| {
                if (bi == fi) return finish(d, k);
            };
            if (d.button_count > 0) finish(d, 0) else finish(d, null);
        },
        .escape => finish(d, null),
        .pressed => |i| {
            if (i == d.browse) return browseKey(d);
            for (d.buttons[0..d.button_count], 0..) |bi, k| {
                if (bi == i) return finish(d, k);
            }
            paint(d);
        },
    }
}

fn finish(d: *Dialog, button: ?usize) void {
    if (d.done) |f| f(d, button);
    close(d);
}

// THE KEY FILE: chosen in the Open dialog
var browse_for: ?*Dialog = null;

fn browseKey(d: *Dialog) void {
    browse_for = d;
    var h = app.host();
    h.owner = d.win.id;
    var sb: [400]u8 = undefined;
    const now = d.field(d.browse_row);
    const start = if (now.len > 0) now else app.join(&sb, app.home, ".SSH");
    filedialog.open(h, .{ .title = "Key file", .start = start }, browsed);
}

fn browsed(path: []const u8) void {
    const d = browse_for orelse return;
    browse_for = null;
    d.ui.get(d.rows[d.browse_row].field).set(path);
    paint(d);
}
