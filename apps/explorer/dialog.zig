// EXPLORER's small windows: prompts, questions, properties, progress
const std = @import("std");
const ex = @import("../explorer.zig");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");
const uikit = @import("../zdos/ui.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const a = ex.a;

pub const Kind = enum { prompt, confirm, info, progress };
pub const Done = *const fn (d: *Dialog) void;

const max_lines = 28;
const max_tabs = 3;
const none = std.math.maxInt(usize);

pub const Dialog = struct {
    win: zwin.Window,
    ui: uikit.Ui,
    kind: Kind,
    width: i32, // logical
    lines: [max_lines][2][160]u8 = undefined, // label, value
    line_len: [max_lines][2]usize = undefined,
    line_count: usize = 0,
    ctx: [700]u8 = undefined, // the caller's (a path)
    ctx_len: usize = 0,
    on_ok: ?Done = null,
    on_cancel: ?Done = null,
    // the widgets' indexes (none: max)
    field: usize = none,
    ok: usize = none,
    cancel: usize = none,
    meter: usize = none, // progress: the bar (a widget)
    // info's pages: tabs over the lines, each line on one
    tabs: usize = none,
    tab_names: [max_tabs][]const u8 = undefined,
    tab_count: usize = 0,
    line_tab: [max_lines]u8 = undefined,

    pub fn text(d: *Dialog) []const u8 {
        return d.ui.get(d.field).value();
    }

    pub fn context(d: *Dialog) []const u8 {
        return d.ctx[0..d.ctx_len];
    }

    pub fn addLine(d: *Dialog, label: []const u8, value: []const u8) void {
        if (d.line_count == max_lines) return;
        const i = d.line_count;
        d.line_len[i][0] = @min(label.len, 160);
        @memcpy(d.lines[i][0][0..d.line_len[i][0]], label[0..d.line_len[i][0]]);
        d.line_len[i][1] = @min(value.len, 160);
        @memcpy(d.lines[i][1][0..d.line_len[i][1]], value[0..d.line_len[i][1]]);
        d.line_tab[i] = @intCast(d.tab_count -| 1);
        d.line_count += 1;
    }

    // A page of an info: the lines added after it are on it
    pub fn addTab(d: *Dialog, name: []const u8) void {
        if (d.tab_count == max_tabs) return;
        d.tab_names[d.tab_count] = name;
        d.tab_count += 1;
        if (d.tabs == none) {
            d.tabs = d.ui.add(.{ .kind = .tabs, .sel = 0 });
        }
        d.ui.get(d.tabs).items = d.tab_names[0..d.tab_count];
    }

    // The page shown (0 without tabs)
    fn page(d: *Dialog) usize {
        if (d.tabs == none) return 0;
        return d.ui.get(d.tabs).sel orelse 0;
    }

    // The most lines on a page
    fn pageLines(d: *Dialog) usize {
        var most: usize = 0;
        for (0..@max(d.tab_count, 1)) |k| {
            var n: usize = 0;
            for (d.line_tab[0..d.line_count]) |lt| n += @intFromBool(lt == k);
            most = @max(most, n);
        }
        return most;
    }

    fn line(d: *Dialog, i: usize, k: usize) []const u8 {
        return d.lines[i][k][0..d.line_len[i][k]];
    }
};

var dialogs: std.ArrayListUnmanaged(*Dialog) = .empty;

pub fn count() usize {
    return dialogs.items.len;
}

pub fn owns(id: u32) ?*Dialog {
    for (dialogs.items) |d| {
        if (d.win.id == id) return d;
    }
    return null;
}

fn button(d: *Dialog, label: []const u8, default: bool) usize {
    var w: uikit.Widget = .{ .kind = .button, .default = default };
    w.set(label);
    return d.ui.add(w);
}

fn new(kind: Kind, title: []const u8, width: i32, ctx: []const u8) ?*Dialog {
    const d = a.create(Dialog) catch return null;
    d.* = .{ .win = undefined, .ui = .{ .fonts = &ex.fonts, .t = ex.t, .s = ex.s, .clipboard = &ex.client }, .kind = kind, .width = width };
    d.ctx_len = @min(ctx.len, d.ctx.len);
    @memcpy(d.ctx[0..d.ctx_len], ctx[0..d.ctx_len]);
    const s = ex.s;
    d.win = ex.client.create(title, @divFloor(ex.info.width - s.px(width), 2), @divFloor(ex.info.height - s.px(200), 2), s.px(width), s.px(120), zwin.Flag.fixed | zwin.Flag.no_minimize | zwin.Flag.no_maximize | zwin.Flag.hidden) catch {
        a.destroy(d);
        return null;
    };
    d.ui.window = &d.win;
    dialogs.append(a, d) catch {};
    // above the window it came from, a question modal to it:
    ex.ownBy(&d.win, kind == .prompt or kind == .confirm);
    return d;
}

// Shown at its size, centred
fn show(d: *Dialog) void {
    layout(d);
    ex.client.show(&d.win, true) catch {};
    paint(d);
}

pub fn prompt(title: []const u8, label: []const u8, initial: []const u8, ctx: []const u8, ok_label: []const u8, on_ok: Done) void {
    const d = new(.prompt, title, 380, ctx) orelse return;
    d.addLine(label, "");
    var f: uikit.Widget = .{ .kind = .field };
    f.set(initial);
    // the name without its extension selected, as Windows:
    f.anchor = 0;
    f.caret = if (std.mem.lastIndexOfScalar(u8, initial, '.')) |k| (if (k > 0) k else initial.len) else initial.len;
    d.field = d.ui.add(f);
    d.ok = button(d, ok_label, true);
    d.cancel = button(d, "Cancel", false);
    d.on_ok = on_ok;
    d.ui.setFocus(d.field);
    show(d);
}

pub fn confirm(title: []const u8, message: []const u8, ctx: []const u8, ok_label: []const u8, on_ok: Done) void {
    const d = new(.confirm, title, 380, ctx) orelse return;
    d.addLine(message, "");
    d.ok = button(d, ok_label, true);
    d.cancel = button(d, "Cancel", false);
    d.on_ok = on_ok;
    d.ui.setFocus(d.ok);
    show(d);
}

// Label, value lines
pub fn info(title: []const u8) ?*Dialog {
    const d = new(.info, title, 420, "") orelse return null;
    d.ok = button(d, "OK", true);
    d.ui.setFocus(d.ok);
    return d;
}

pub fn showInfo(d: *Dialog) void {
    show(d);
}

// SETTINGS.APP (one at a time: a second one shows the first) at a
// page, "" its first
pub fn settings(page: []const u8) void {
    var b: [40]u8 = undefined;
    ex.run(std.fmt.bufPrint(&b, "{c}:\\APPS\\SETTINGS.APP", .{ex.drive}) catch return, page, null);
}

// For an operation started away from a file manager (the desktop)
pub fn progress(title: []const u8, on_cancel: Done) ?*Dialog {
    const d = new(.progress, title, 400, "") orelse return null;
    d.addLine("", "");
    d.meter = d.ui.add(.{ .kind = .progress, .max = 1000 });
    d.cancel = button(d, "Cancel", false);
    d.on_cancel = on_cancel;
    show(d);
    return d;
}

pub fn setProgress(d: *Dialog, label: []const u8, fraction: f32) void {
    d.line_len[0][0] = @min(label.len, 160);
    @memcpy(d.lines[0][0][0..d.line_len[0][0]], label[0..d.line_len[0][0]]);
    d.ui.get(d.meter).pos = @intFromFloat(std.math.clamp(fraction, 0, 1) * 1000);
    paint(d);
}

pub fn close(d: *Dialog) void {
    ex.client.destroy(&d.win);
    for (dialogs.items, 0..) |x, i| if (x == d) {
        _ = dialogs.swapRemove(i);
        break;
    };
    d.ui.deinit();
    a.destroy(d);
}

pub fn relayoutAll() void {
    for (dialogs.items) |d| {
        d.ui.s = ex.s;
        d.ui.t = ex.t;
        layout(d);
        paint(d);
    }
}

// LAYOUT: lines, then the widgets; the window as tall as needed

fn layout(d: *Dialog) void {
    const s = ex.s;
    const W = s.px(d.width);
    const pad = s.px(18);
    const bh = s.px(Theme.button_height);
    const rh = s.px(Theme.row_height + 4);
    var y = pad;
    switch (d.kind) {
        .prompt => {
            y += rh;
            d.ui.get(d.field).rect = Rect.xywh(pad, y, W - 2 * pad, s.px(Theme.field_height));
            y += s.px(Theme.field_height) + pad;
        },
        .confirm, .progress => {
            y += rh;
            if (d.kind == .progress) {
                d.ui.get(d.meter).rect = Rect.xywh(pad, y + s.px(4), W - 2 * pad, s.px(10));
                y += s.px(22);
            }
            y += s.px(8);
        },
        .info => {
            if (d.tabs != none) {
                d.ui.get(d.tabs).rect = Rect.xywh(pad, y, W - 2 * pad, s.px(Theme.row_height + 8));
                y += s.px(Theme.row_height + 8) + s.px(10);
            }
            y += @as(i32, @intCast(d.pageLines())) * rh + s.px(8);
        },
    }
    // the buttons, right to left:
    const bw = s.px(75);
    var x = W - pad;
    var order: [3]usize = undefined;
    const buttons: []const usize = switch (d.kind) {
        .prompt, .confirm => blk: {
            order[0] = d.cancel;
            order[1] = d.ok;
            break :blk order[0..2];
        },
        .info => blk: {
            order[0] = d.ok;
            break :blk order[0..1];
        },
        .progress => blk: {
            order[0] = d.cancel;
            break :blk order[0..1];
        },
    };
    for (buttons) |bi| {
        x -= bw;
        d.ui.get(bi).rect = Rect.xywh(x, y, bw, bh);
        x -= s.px(8);
    }
    const h = y + bh + pad;
    if (d.win.surface.height != h or d.win.surface.width != W) {
        ex.client.move(&d.win, @divFloor(ex.info.width - W, 2), @divFloor(ex.info.height - h, 2), W, h) catch {};
    }
}

fn paint(d: *Dialog) void {
    paintIn(d, null);
}

// The window, or only part of it (a caret, a hover)
fn paintIn(d: *Dialog, part: ?Rect) void {
    const t = ex.t;
    const s = ex.s;
    d.ui.t = t;
    d.ui.s = s;
    var only = gdi.Region.init(a);
    defer only.deinit();
    if (part) |r| only.set(r) catch return;
    var c = gdi.Canvas.init(&d.win.surface, if (part != null) &only else null);
    const all = d.win.surface.bounds();
    c.fill(all, t.background);
    const f = ex.ui() orelse return;
    const pad = s.px(18);
    const rh = s.px(Theme.row_height + 4);
    var y = pad;
    switch (d.kind) {
        .prompt, .confirm => ex.textIn(&c, f, Rect.xywh(pad, y, all.width() - 2 * pad, rh), pad, d.line(0, 0), t.text),
        .progress => {
            ex.textIn(&c, f, Rect.xywh(pad, y, all.width() - 2 * pad, rh), pad, d.line(0, 0), t.text);
        },
        .info => {
            const dim = ex.font(Theme.text_size, t.text_weight) orelse f;
            if (d.tabs != none) y += s.px(Theme.row_height + 8) + s.px(10);
            const pg = d.page();
            for (0..d.line_count) |i| {
                if (d.tabs != none and d.line_tab[i] != pg) continue;
                const r = Rect.xywh(pad, y, all.width() - 2 * pad, rh);
                ex.textIn(&c, dim, r, pad, d.line(i, 0), t.text_dim);
                ex.textIn(&c, f, r, pad + s.px(110), d.line(i, 1), t.text);
                y += rh;
            }
        },
    }
    d.ui.draw(&c);
    ex.client.present(&d.win, if (part) |r| r.intersect(all) else all) catch {};
}

// A progress bar in r, done of 1, as the kit's (Files' footer)
pub fn bar(c: *gdi.Canvas, r: Rect, done: f32) void {
    var u: uikit.Ui = .{ .fonts = &ex.fonts, .t = ex.t, .s = ex.s };
    u.progressBar(c, r, done, true);
}

pub fn event(d: *Dialog, e: zwin.Event) void {
    const K = zwin.EventKind;
    switch (e.kind) {
        K.close => {
            if (d.on_cancel) |f| f(d);
            return close(d);
        },
        K.size => {
            ex.client.refresh(&d.win) catch {};
            return paint(d);
        },
        else => {},
    }
    switch (d.ui.event(e)) {
        .none, .activate, .header => {},
        .redraw => if (d.ui.takeHover()) |r| paintIn(d, r) else paint(d),
        .changed => paint(d),
        .enter => finish(d, true),
        .escape => finish(d, false),
        .pressed => |i| {
            if (i == d.ok) return finish(d, true);
            if (i == d.cancel) return finish(d, false);
            paint(d);
        },
    }
}

fn finish(d: *Dialog, ok: bool) void {
    if (ok) {
        if (d.on_ok) |f| f(d);
    } else if (d.on_cancel) |f| f(d);
    close(d);
}

// The caret of a prompt blinks
pub fn tick() void {
    for (dialogs.items) |d| {
        if (d.kind != .prompt) continue;
        d.ui.blink = !d.ui.blink;
        paintIn(d, d.ui.caretArea());
    }
}
