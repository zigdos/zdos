// Widgets on a ZWIN window for ZDOS's Zig programs, in the theme's
// look, with tooltips; Tab moves the focus, Enter the default button.
// A click into a field selects all, a double click a word, dragging or
// Shift with the arrows a part; Ctrl+A / C / X / V.
const std = @import("std");
const zdos = @import("zdos.zig");
const gdi = @import("gdi/gdi.zig");
const zwin = @import("zwin.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const bar = gdi.scrollbar;
const a = zdos.allocator;
const undo = @import("undo.zig");
const popup = @import("popup.zig");

// UNDO OF A FIELD'S OR A TEXT'S EDITS (Ctrl+Z, Ctrl+Y): each change
// what was at at and what came in its place; letters typed one after
// another one step until a space, Backspace's and Delete's runs one
const Edit = struct {
    at: usize,
    old: []u8, // what was there
    new: []u8, // what came
    caret: usize, // before
    anchor: usize,

    pub fn undo(e: *Edit, w: *Widget) void {
        w.replaceRaw(e.at, e.new.len, e.old);
        w.caret = e.caret;
        w.anchor = e.anchor;
    }

    pub fn redo(e: *Edit, w: *Widget) void {
        w.replaceRaw(e.at, e.old.len, e.new);
        w.caret = e.at + e.new.len;
        w.anchor = w.caret;
    }

    pub fn deinit(e: *Edit) void {
        a.free(e.old);
        a.free(e.new);
    }

    pub fn merge(e: *Edit, next: *Edit) bool {
        // a letter typed right after the last (one code point, no
        // space after a word's end)
        if (e.old.len == 0 and next.old.len == 0 and next.at == e.at + e.new.len and next.new.len > 0 and next.new.len <= 4 and (std.unicode.utf8ByteSequenceLength(next.new[0]) catch 0) == next.new.len) {
            const space = next.new[0] == ' ' or next.new[0] == '\n' or next.new[0] == '\t';
            const was_space = e.new.len > 0 and (e.new[e.new.len - 1] == ' ' or e.new[e.new.len - 1] == '\n');
            if (space and !was_space) return false;
            const joined = std.mem.concat(a, u8, &.{ e.new, next.new }) catch return false;
            a.free(e.new);
            e.new = joined;
            next.deinit();
            return true;
        }
        // Backspace's run: next ends where this began
        if (e.new.len == 0 and next.new.len == 0 and next.old.len > 0 and next.at + next.old.len == e.at) {
            const joined = std.mem.concat(a, u8, &.{ next.old, e.old }) catch return false;
            a.free(e.old);
            e.old = joined;
            e.at = next.at;
            next.deinit();
            return true;
        }
        // Delete's run: next at the same place
        if (e.new.len == 0 and next.new.len == 0 and next.old.len > 0 and next.at == e.at) {
            const joined = std.mem.concat(a, u8, &.{ e.old, next.old }) catch return false;
            a.free(e.old);
            e.old = joined;
            next.deinit();
            return true;
        }
        return false;
    }
};

const History = undo.Stack(Edit);

pub const Kind = enum { button, field, check, radio, label, slider, ipv4, list, dropdown, text, progress, tabs, date, time, spin };

// A list's column (none: one, no header): width logical, 0 the rest
pub const Column = struct {
    title: []const u8 = "",
    width: i32 = 0,
    right: bool = false, // its text at the right (numbers)
};

// A list's rows, the program's: how many, a cell's text (into buf or
// its own), an icon, whether one is marked (many selected); checked:
// a check box before each row, toggle its click (or Space): the
// program flips it, the list says changed
pub const Source = struct {
    ctx: *anyopaque,
    count: *const fn (ctx: *anyopaque) usize,
    cell: *const fn (ctx: *anyopaque, row: usize, col: usize, buf: []u8) []const u8,
    icon: ?*const fn (ctx: *anyopaque, row: usize) ?gdi.icons.Kind = null,
    marked: ?*const fn (ctx: *anyopaque, row: usize) bool = null,
    checked: ?*const fn (ctx: *anyopaque, row: usize) bool = null,
    toggle: ?*const fn (ctx: *anyopaque, row: usize) void = null,
};

// LAYOUT: rows of widgets down an area, the theme's gaps between;
// sizes logical, a cell 0 wide: the row's rest
pub const Layout = struct {
    s: gdi.Scale,
    area: Rect,
    x: i32,
    y: i32,
    h: i32 = 0, // the row's height
    started: bool = false,

    pub fn init(s: gdi.Scale, area: Rect) Layout {
        return .{ .s = s, .area = area, .x = area.left, .y = area.top };
    }

    // A new row under the last, height tall
    pub fn row(l: *Layout, height: i32) void {
        if (l.started) l.y += l.h + l.s.px(Theme.gap);
        l.started = true;
        l.x = l.area.left;
        l.h = l.s.px(height);
    }

    // Room left out, under the last row
    pub fn space(l: *Layout, height: i32) void {
        l.y += l.s.px(height);
    }

    // The row's next cell
    pub fn cell(l: *Layout, width: i32) Rect {
        const w = if (width > 0) l.s.px(width) else @max(0, l.area.right - l.x);
        const r = Rect.xywh(l.x, l.y, w, l.h);
        l.x += w + l.s.px(Theme.gap);
        return r;
    }

    // Under the last row
    pub fn bottom(l: *const Layout) i32 {
        return l.y + l.h;
    }
};

// A button's drawing instead of its text, in strokes as the
// title bar's buttons (the text stays, for its name)
pub const Glyph = enum { none, back, forward, up };

pub const Widget = struct {
    kind: Kind,
    rect: Rect = .{}, // pixels, in the window
    text: [256]u8 = undefined,
    len: usize = 0,
    caret: usize = 0,
    anchor: usize = 0, // the selection's other end
    password: bool = false,
    default: bool = false, // a button pressed by Enter
    checked: bool = false,
    hot: bool = false,
    pressed: bool = false,
    visible: bool = true,
    enabled: bool = true, // false: dim, not clicked or focused
    // a toolbar's: a face only under the mouse; a list: on the
    // program's panel (no frame, no fill)
    flat: bool = false,
    // what it stands on: a card's colour (else the theme's background)
    ground: ?u32 = null,
    glyph: Glyph = .none,
    group: u8 = 0, // radio buttons of one group
    id: u32 = 0,
    // a slider's and a spin's: pos from min to max, step for the
    // arrows (a spin's text the number typed)
    min: i32 = 0,
    max: i32 = 100,
    pos: i32 = 0,
    step: i32 = 1,
    // LISTS (list): rows from source, its columns; dropdowns and tabs:
    // items; the first row (a text's line) shown, the selected one
    source: ?Source = null,
    columns: []const Column = &.{},
    items: []const []const u8 = &.{},
    top: usize = 0,
    sel: ?usize = null,
    hot_row: ?usize = null,
    hot_check: bool = false, // a list's: the pointer on hot_row's check box
    sort: ?usize = null, // the column whose header was clicked last
    descending: bool = false, // clicked again
    open: bool = false, // a dropdown's list shown
    // MULTI-LINE TEXT (text): its own (Ui.deinit frees it), caret and
    // anchor in it
    body: std.ArrayListUnmanaged(u8) = .empty,
    read_only: bool = false,
    // a tooltip, after a moment's hover (a glyph button: its name)
    tip: []const u8 = "",
    // A DATE or TIME: year, month, day, hour, minute, second (a date
    // its first three, a time its last); caret the part in hand,
    // anchor its digits typed; a date's calendar: open
    stamp: [6]u16 = .{ 2000, 1, 1, 0, 0, 0 },
    // a field's or text's edits, for Ctrl+Z (made at the first)
    history: ?*History = null,

    pub fn value(w: *const Widget) []const u8 {
        return w.text[0..w.len];
    }

    // A spin's number, as its text too
    pub fn setNumber(w: *Widget, v: i32) void {
        w.pos = std.math.clamp(v, w.min, w.max);
        var b: [16]u8 = undefined;
        w.set(std.fmt.bufPrint(&b, "{d}", .{w.pos}) catch "");
    }

    // A spin moved by d steps; false: it was at its end
    fn spinBy(w: *Widget, d: i32) bool {
        const was = w.pos;
        w.setNumber(w.pos +| d *| @max(1, w.step));
        w.selectAll();
        return w.pos != was;
    }

    // A spin's text typed: pos when it's a number in range
    fn spinTyped(w: *Widget) void {
        const v = std.fmt.parseInt(i32, std.mem.trim(u8, w.value(), " "), 10) catch return;
        if (v >= w.min and v <= w.max) w.pos = v;
    }

    pub fn setStamp(w: *Widget, v: [6]u16) void {
        w.stamp = v;
        fixStamp(&w.stamp);
        w.anchor = 0;
    }

    // The stamp's index of part k (0-2) of a date or time
    fn stampIndex(w: *const Widget, k: usize) usize {
        return if (w.kind == .time) 3 + k else k;
    }

    // A list's rows, a dropdown's or tabs' items
    pub fn rows(w: *const Widget) usize {
        if (w.kind == .list) return if (w.source) |src| src.count(src.ctx) else 0;
        return w.items.len;
    }

    // The chosen item (dropdown, tabs), "" none
    pub fn choice(w: *const Widget) []const u8 {
        const k = w.sel orelse return "";
        return if (k < w.items.len) w.items[k] else "";
    }

    // The text's bytes, a field's or a multi-line text's
    fn raw(w: *const Widget) []const u8 {
        return if (w.kind == .text) w.body.items else w.text[0..w.len];
    }

    // count bytes at at replaced by b, nothing recorded (a field's
    // fixed room cuts b)
    fn replaceRaw(w: *Widget, at: usize, count: usize, b: []const u8) void {
        if (w.kind == .text) {
            w.body.replaceRange(a, at, count, b) catch {};
            return;
        }
        const n = @min(b.len, w.text.len - (w.len - count));
        // the rest moved to its new place: from its end when it moves
        // right (overlapping, a forward copy would smear its first byte)
        const tail = w.len - at - count;
        if (n > count) {
            std.mem.copyBackwards(u8, w.text[at + n ..][0..tail], w.text[at + count .. w.len]);
        } else std.mem.copyForwards(u8, w.text[at + n ..][0..tail], w.text[at + count .. w.len]);
        @memcpy(w.text[at..][0..n], b[0..n]);
        w.len = w.len - count + n;
    }

    // The same, kept for Ctrl+Z
    fn change(w: *Widget, at: usize, count: usize, b: []const u8) void {
        const cut = if (w.kind == .text) b else b[0..@min(b.len, w.text.len - (w.len - count))];
        if (count == 0 and cut.len == 0) return;
        record: {
            if (w.history == null) {
                const h = a.create(History) catch break :record;
                h.* = .{ .limit = 200 };
                w.history = h;
            }
            const old = a.dupe(u8, w.raw()[at..][0..count]) catch break :record;
            const new = a.dupe(u8, cut) catch {
                a.free(old);
                break :record;
            };
            w.history.?.push(.{ .at = at, .old = old, .new = new, .caret = w.caret, .anchor = w.anchor });
        }
        w.replaceRaw(at, count, cut);
    }

    // Ctrl+Z, Ctrl+Y: false with nothing to undo or redo
    fn undoStep(w: *Widget, back: bool) bool {
        const h = w.history orelse return false;
        return if (back) h.undo(w) else h.redo(w);
    }

    // A text set by the program: no edits before it to undo
    fn forget(w: *Widget) void {
        const h = w.history orelse return;
        h.deinit();
        a.destroy(h);
        w.history = null;
    }

    pub fn setBody(w: *Widget, t: []const u8) void {
        w.forget();
        w.body.clearRetainingCapacity();
        w.body.appendSlice(a, t) catch {};
        w.caret = 0;
        w.anchor = 0;
        w.top = 0;
    }

    pub fn bodyText(w: *const Widget) []const u8 {
        return w.body.items;
    }

    // Its tooltip: the one set, else a glyph button's name
    pub fn tipText(w: *const Widget) []const u8 {
        if (w.tip.len > 0) return w.tip;
        return if (w.kind == .button and w.glyph != .none) w.value() else "";
    }

    fn bodyDeleteSel(w: *Widget) bool {
        const l = w.lo();
        const h = w.hi();
        if (l == h) return false;
        w.change(l, h - l, "");
        w.caret = l;
        w.anchor = l;
        return true;
    }

    // b in place of the selection (one step to undo)
    fn bodyInsert(w: *Widget, b: []const u8) void {
        const l = w.lo();
        w.change(l, w.hi() - l, b);
        w.caret = l + b.len;
        w.anchor = w.caret;
    }

    pub fn set(w: *Widget, t: []const u8) void {
        w.forget();
        w.len = @min(t.len, w.text.len);
        @memcpy(w.text[0..w.len], t[0..w.len]);
        w.caret = w.len;
        w.anchor = w.len;
    }

    pub fn selectAll(w: *Widget) void {
        w.anchor = 0;
        w.caret = w.len;
    }

    fn lo(w: *const Widget) usize {
        return @min(w.caret, w.anchor);
    }

    fn hi(w: *const Widget) usize {
        return @max(w.caret, w.anchor);
    }

    fn deleteSel(w: *Widget) bool {
        const l = w.lo();
        const h = w.hi();
        if (l == h) return false;
        w.change(l, h - l, "");
        w.caret = l;
        w.anchor = l;
        return true;
    }

    // AN IPV4 ADDRESS: text "a.b.c.d" (octets may be empty), caret
    // the octet in hand, anchor 1 while it is selected (typing
    // replaces it)

    pub fn octet(w: *const Widget, k: usize) []const u8 {
        var it = std.mem.splitScalar(u8, w.value(), '.');
        var i: usize = 0;
        while (it.next()) |p| : (i += 1) {
            if (i == k) return p[0..@min(p.len, 3)];
        }
        return "";
    }

    fn setOctet(w: *Widget, k: usize, v: []const u8) void {
        var b: [16]u8 = undefined;
        var n: usize = 0;
        for (0..4) |j| {
            const o = if (j == k) v else w.octet(j);
            const m = @min(o.len, 3);
            if (j > 0) {
                b[n] = '.';
                n += 1;
            }
            @memcpy(b[n..][0..m], o[0..m]);
            n += m;
        }
        @memcpy(w.text[0..n], b[0..n]);
        w.len = n;
    }

    // From "192.168.1.50" (digits kept, at most 3 an octet); "" empties
    pub fn setAddress(w: *Widget, t: []const u8) void {
        var it = std.mem.splitScalar(u8, std.mem.trim(u8, t, " \t"), '.');
        w.len = 0;
        w.setOctet(0, "");
        for (0..4) |k| {
            const part = it.next() orelse break;
            var d: [3]u8 = undefined;
            var m: usize = 0;
            for (part) |c| {
                if (std.ascii.isDigit(c) and m < 3) {
                    d[m] = c;
                    m += 1;
                }
            }
            w.setOctet(k, d[0..m]);
        }
        w.caret = 0;
        w.anchor = 0;
    }

    // All four octets given; null otherwise
    pub fn address(w: *const Widget) ?[4]u8 {
        var out: [4]u8 = undefined;
        for (&out, 0..) |*o, k| {
            const t = w.octet(k);
            if (t.len == 0) return null;
            o.* = std.fmt.parseInt(u8, t, 10) catch return null;
        }
        return out;
    }

    pub fn blank(w: *const Widget) bool {
        for (0..4) |k| {
            if (w.octet(k).len > 0) return false;
        }
        return true;
    }

    // b in place of the selection (one step to undo), cut to the room
    fn insert(w: *Widget, b: []const u8) void {
        const l = w.lo();
        const was = w.len;
        const count = w.hi() - l;
        w.change(l, count, b);
        w.caret = l + (w.len + count - was);
        w.anchor = w.caret;
    }
};

fn prevCp(t: []const u8, i: usize) usize {
    if (i == 0) return 0;
    var k = i - 1;
    while (k > 0 and t[k] & 0xC0 == 0x80) k -= 1;
    return k;
}

fn nextCp(t: []const u8, i: usize) usize {
    if (i >= t.len) return t.len;
    var k = i + 1;
    while (k < t.len and t[k] & 0xC0 == 0x80) k += 1;
    return k;
}

// A word's characters (paths break at \ / . and spaces)
fn wordChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '-' or c >= 0x80;
}

// An arrow in r's middle: a shaft and an open head, rounded strokes
// a bit heavier than the title bar's
fn drawGlyph(c: *gdi.Canvas, s: gdi.Scale, r: Rect, g: Glyph, ink: u32) void {
    const w = @round(@max(1.5, s.size(1.75)));
    const odd: f32 = if (@mod(w, 2) == 1) 0.5 else 0;
    const cx = @floor(@as(f32, @floatFromInt(r.left + r.right)) / 2) + odd;
    const cy = @floor(@as(f32, @floatFromInt(r.top + r.bottom)) / 2) + odd;
    const h: f32 = @floatFromInt(s.px(6)); // half the arrow
    const k: f32 = @round(h * 0.7); // the head's
    switch (g) {
        .none => {},
        .back => {
            c.polyline(&.{ .{ cx + h, cy }, .{ cx - h, cy } }, w, ink);
            c.polyline(&.{ .{ cx - h + k, cy - k }, .{ cx - h, cy }, .{ cx - h + k, cy + k } }, w, ink);
        },
        .forward => {
            c.polyline(&.{ .{ cx - h, cy }, .{ cx + h, cy } }, w, ink);
            c.polyline(&.{ .{ cx + h - k, cy - k }, .{ cx + h, cy }, .{ cx + h - k, cy + k } }, w, ink);
        },
        .up => {
            c.polyline(&.{ .{ cx, cy + h }, .{ cx, cy - h } }, w, ink);
            c.polyline(&.{ .{ cx - k, cy - h + k }, .{ cx, cy - h }, .{ cx + k, cy - h + k } }, w, ink);
        },
    }
}

// A status bar's part: width in logical px, 0: the rest (one part)
pub const StatusPart = struct {
    text: []const u8,
    width: i32 = 0,
};

pub const status_height = 24; // logical, as COMCTL's

const drop_rows = 8; // a dropdown's list at most, then it scrolls

fn listBar(n: usize, shown: usize, top: usize) bar.Bar {
    return .{ .min = 0, .max = @max(0, @as(i32, @intCast(n)) - 1), .page = @intCast(shown), .pos = @intCast(top) };
}

// A flat list's hot row: on a panel, as plain as a menu bar's
pub fn flatHover(t: *const gdi.Theme) u32 {
    return gdi.mix(t.panel, t.text, 36);
}

// A check box's square, ticked when on
fn checkBox(c: *gdi.Canvas, s: gdi.Scale, t: *const Theme, box: Rect, on: bool, hot: bool, ring: bool) void {
    const brad: f32 = @floatFromInt(s.px(3));
    c.fillRound(box, brad, if (hot) t.button_hover else t.face);
    c.frameRound(box, brad, @floatFromInt(s.line(1)), if (ring) t.focus else t.border);
    if (!on) return;
    const fx: f32 = @floatFromInt(box.left);
    const fy: f32 = @floatFromInt(box.top);
    const side: f32 = @floatFromInt(box.width());
    c.polyline(&.{ .{ fx + side * 0.24, fy + side * 0.52 }, .{ fx + side * 0.43, fy + side * 0.70 }, .{ fx + side * 0.77, fy + side * 0.32 } }, @max(1.5, side * 0.14), t.text);
}

// A list row's check box (rows: the rows' area, y the row's top)
fn rowCheck(s: gdi.Scale, left: i32, y: i32, rh: i32) Rect {
    const size = s.px(Theme.check_size);
    return Rect.xywh(left + s.px(6), y + @divFloor(rh - size, 2), size, size);
}

// A spin's arrows: the right end of its box
fn spinArrows(r: Rect, s: gdi.Scale) Rect {
    return .{ .left = r.right - s.px(20), .top = r.top, .right = r.right, .bottom = r.bottom };
}

// A small "v" (a dropdown's)
fn chevron(c: *gdi.Canvas, s: gdi.Scale, x: i32, y: i32, ink: u32) void {
    const cx: f32 = @as(f32, @floatFromInt(x)) + 0.5;
    const cy: f32 = @as(f32, @floatFromInt(y)) + 0.5;
    const h: f32 = @floatFromInt(s.px(4));
    c.polyline(&.{ .{ cx - h, cy - h / 2 }, .{ cx, cy + h / 2 }, .{ cx + h, cy - h / 2 } }, @max(1.25, s.size(1.5)), ink);
}

// An "^" (a time's spin up)
fn chevronUp(c: *gdi.Canvas, s: gdi.Scale, x: i32, y: i32, ink: u32) void {
    const cx: f32 = @as(f32, @floatFromInt(x)) + 0.5;
    const cy: f32 = @as(f32, @floatFromInt(y)) + 0.5;
    const h: f32 = @floatFromInt(s.px(3));
    c.polyline(&.{ .{ cx - h, cy + h / 2 }, .{ cx, cy - h / 2 }, .{ cx + h, cy + h / 2 } }, @max(1.25, s.size(1.5)), ink);
}

// A "<" or ">" (a calendar's months)
fn chevronSide(c: *gdi.Canvas, s: gdi.Scale, x: i32, y: i32, right: bool, ink: u32) void {
    const cx: f32 = @as(f32, @floatFromInt(x)) + 0.5;
    const cy: f32 = @as(f32, @floatFromInt(y)) + 0.5;
    const h: f32 = @floatFromInt(s.px(4));
    const d: f32 = if (right) h / 2 else -h / 2;
    c.polyline(&.{ .{ cx - d, cy - h }, .{ cx + d, cy }, .{ cx - d, cy + h } }, @max(1.25, s.size(1.5)), ink);
}

// DATES AND TIMES

pub fn daysIn(year: u16, month: u16) u16 {
    return switch (month) {
        2 => if (year % 4 == 0 and (year % 100 != 0 or year % 400 == 0)) 29 else 28,
        4, 6, 9, 11 => 30,
        else => 31,
    };
}

// 0 Monday ... 6 Sunday
fn weekday(year: u16, month: u16, day: u16) u16 {
    const t = [_]u16{ 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 };
    const y = if (month < 3) year - 1 else year;
    const sun0 = (y + y / 4 - y / 100 + y / 400 + t[month - 1] + day) % 7; // 0 Sunday
    return (sun0 + 6) % 7;
}

// Stamp part k's range (the years FAT keeps)
fn partRange(st: [6]u16, k: usize) [2]u16 {
    return switch (k) {
        0 => .{ 1980, 2107 },
        1 => .{ 1, 12 },
        2 => .{ 1, daysIn(st[0], st[1]) },
        3 => .{ 0, 23 },
        else => .{ 0, 59 },
    };
}

fn fixStamp(st: *[6]u16) void {
    for (0..6) |k| {
        const r = partRange(st.*, k);
        st[k] = std.math.clamp(st[k], r[0], r[1]);
    }
}

const month_names = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
const day_initials = [_][]const u8{ "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" };

// A calendar's parts: its month's arrows, a day
const CalHit = union(enum) { none, prev, next, day: u16 };

pub const Ui = struct {
    fonts: *gdi.Fonts,
    t: *const Theme = &gdi.dark,
    s: gdi.Scale = .{},
    widgets: std.ArrayListUnmanaged(Widget) = .empty,
    focus: ?usize = null,
    cues: bool = false, // the focus ring: after Tab
    blink: bool = true,
    capture: ?usize = null,
    dragging: ?usize = null, // a field selected by the mouse
    sliding: ?usize = null, // a slider's thumb held
    clipboard: ?*zwin.Client = null, // for Ctrl+C / X / V
    last_click: struct { i: ?usize = null, at: u64 = 0, row: ?usize = null } = .{},
    thumb: ?struct { i: usize, grab: i32 } = null, // a scroll bar's held
    hover: ?usize = null, // the widget under the pointer (tooltips)
    hover_at: u64 = 0,
    tip_on: bool = false,
    mods: u32 = 0, // the last click's or key's (a list's Shift, Ctrl)
    want_x: ?i32 = null, // a text's caret going up and down: its x
    bounds: Rect = .{ .right = 1 << 20, .bottom = 1 << 20 }, // the picture's
    hover_area: ?Rect = null, // a .redraw for hover only: what changed
    beam: bool = false, // ZWIN's I-beam asked for (over typed text)
    // the window it is in (its place on the screen): with it fields
    // and texts get the edit menu at the right button (editMenu)
    window: ?*const zwin.Window = null,

    // The focused field's (a caret's blink: all that changes), null none
    pub fn caretArea(u: *Ui) ?Rect {
        const i = u.focus orelse return null;
        const w = u.get(i);
        return switch (w.kind) {
            .field, .spin, .ipv4, .text => if (w.visible) w.rect else null,
            else => null,
        };
    }

    // After a .redraw: the part a hover changed, when that's all (the
    // program may repaint just it); null: repaint everything
    pub fn takeHover(u: *Ui) ?Rect {
        defer u.hover_area = null;
        return u.hover_area;
    }

    // The widgets and their texts' memory
    pub fn deinit(u: *Ui) void {
        for (u.widgets.items) |*w| {
            w.forget();
            w.body.deinit(a);
        }
        u.widgets.deinit(a);
    }

    // From the program's timer: true when a tooltip is due (draw)
    pub fn tick(u: *Ui, now: u64) bool {
        const i = u.hover orelse return false;
        if (u.tip_on or u.get(i).tipText().len == 0 or now -% u.hover_at < 600) return false;
        u.tip_on = true;
        return true;
    }

    pub fn add(u: *Ui, w: Widget) usize {
        u.widgets.append(a, w) catch return 0;
        return u.widgets.items.len - 1;
    }

    pub fn get(u: *Ui, i: usize) *Widget {
        return &u.widgets.items[i];
    }

    pub fn font(u: *Ui, size: f32, weight: u16) ?*gdi.Font {
        return u.fonts.get(.{ .size = size, .weight = weight }, u.s.dpi) catch null;
    }

    pub fn ui(u: *Ui) ?*gdi.Font {
        return u.font(Theme.text_size, u.t.text_weight);
    }

    // Text centred in r's height at x, cut to r (and c's clip)
    pub fn textMid(u: *Ui, c: *gdi.Canvas, f: *gdi.Font, r: Rect, x: i32, text: []const u8, color: u32) void {
        _ = u;
        var clip = gdi.Region.init(a);
        defer clip.deinit();
        clip.set(r) catch return;
        if (c.clip) |cc| {
            var both = gdi.Region.init(a);
            defer both.deinit();
            for (cc.items()) |q| both.add(q.intersect(r)) catch {};
            clip.copyFrom(&both) catch return;
        }
        var sub = gdi.Canvas.init(c.surface, &clip);
        const y = r.top + @divFloor(r.height() - (f.ascent + f.descent), 2) + f.ascent;
        f.draw(&sub, x, y, text, color);
    }

    // A status bar as COMCTL's (msctls_statusbar32): r along the
    // window's bottom, status_height tall; the first part's text
    // plain, the others dim, a line between them
    pub fn statusBar(u: *Ui, c: *gdi.Canvas, r: Rect, parts: []const StatusPart) void {
        const t = u.t;
        const s = u.s;
        c.fill(r, t.panel);
        c.fill(.{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.top + s.line(1) }, t.border);
        const f = u.ui() orelse return;
        var fixed: i32 = 0;
        for (parts) |p| fixed += s.px(p.width);
        var left = r.left + s.px(8);
        for (parts, 0..) |p, i| {
            const right = if (p.width == 0) r.right - fixed else left - s.px(8) + s.px(p.width);
            const tr = Rect{ .left = left, .top = r.top, .right = right - s.px(8), .bottom = r.bottom };
            u.textMid(c, f, tr, left, p.text, if (i == 0) t.text else t.text_dim);
            if (i + 1 < parts.len) c.fill(.{ .left = right, .top = r.top + s.px(5), .right = right + s.line(1), .bottom = r.bottom - s.px(5) }, t.border);
            left = right + s.px(8);
        }
    }

    pub fn draw(u: *Ui, c: *gdi.Canvas) void {
        u.drawRange(c, 0, u.widgets.items.len);
        u.drawOverlays(c);
    }

    // Those from first to end only (a scrolled part, cut by c's clip);
    // drawOverlays after the last part
    pub fn drawRange(u: *Ui, c: *gdi.Canvas, first: usize, end: usize) void {
        u.bounds = c.surface.bounds();
        for (u.widgets.items[first..end], first..) |*w, i| {
            if (w.visible) u.drawOne(c, w, u.focus == i);
        }
    }

    // Over the widgets: an open dropdown's list, the tooltip
    pub fn drawOverlays(u: *Ui, c: *gdi.Canvas) void {
        u.bounds = c.surface.bounds();
        for (u.widgets.items) |*w| {
            if (w.kind == .dropdown and w.open and w.visible) u.drawDrop(c, w);
            if (w.kind == .date and w.open and w.visible) u.drawCalendar(c, w);
        }
        u.drawTip(c);
    }

    pub fn drawOne(u: *Ui, c: *gdi.Canvas, w: *Widget, focused: bool) void {
        const t = u.t;
        const s = u.s;
        const rad: f32 = @floatFromInt(s.px(Theme.radius));
        const f = u.ui() orelse return;
        const bg = w.ground orelse t.background;
        switch (w.kind) {
            .label => {
                c.fill(w.rect, bg);
                u.textMid(c, f, w.rect, w.rect.left, w.value(), t.text);
            },
            .button => {
                // a toolbar's (flat) takes the panels' grey, as the menu bar
                var face = if (w.default) t.default_face else if (w.pressed) (if (w.flat) t.face_pressed else t.button_pressed) else if (w.hot) (if (w.flat) t.face_hover else t.button_hover) else t.face;
                if (w.default and w.hot) face = gdi.mix(t.default_face, 0xFFFFFF, 24);
                if (w.default and w.pressed) face = gdi.mix(t.default_face, 0x000000, 60);
                c.fill(w.rect, bg);
                // the face the whole rectangle (as tall as a field beside
                // it, as Win32's), the focus ring inside it
                if (!w.flat or w.hot or w.pressed) c.fillRound(w.rect, rad, face);
                // a plain button's edge (white on the window's grey):
                if (!w.flat and !w.default) c.frameRound(w.rect, rad, @floatFromInt(s.line(1)), if (w.hot and w.enabled) t.focus else gdi.mix(t.border, face, 100));
                if (focused and u.cues) c.frameRound(w.rect.inset(s.px(3)), @max(1, rad - @as(f32, @floatFromInt(s.px(2)))), @floatFromInt(s.line(1)), if (w.default) t.default_text else t.focus);
                const ink = if (!w.enabled) gdi.mix(t.background, t.text_dim, 140) else if (w.default) t.default_text else t.text;
                if (w.glyph != .none) return drawGlyph(c, s, w.rect, w.glyph, ink);
                const bf = u.font(Theme.text_size, if (w.default) 600 else 500) orelse f;
                const tw = bf.measure(w.value());
                u.textMid(c, bf, w.rect, w.rect.left + @divFloor(w.rect.width() - tw, 2), w.value(), ink);
            },
            .check, .radio => {
                c.fill(w.rect, bg);
                const size = s.px(Theme.check_size);
                const box = Rect.xywh(w.rect.left, w.rect.top + @divFloor(w.rect.height() - size, 2), size, size);
                if (w.kind == .radio) {
                    const brad = @as(f32, @floatFromInt(size)) / 2;
                    c.fillRound(box, brad, if (w.hot) t.button_hover else t.face);
                    c.frameRound(box, brad, @floatFromInt(s.line(1)), if (focused and u.cues) t.focus else t.border);
                    if (w.checked) {
                        const dot = box.inset(s.px(4));
                        c.fillRound(dot, @as(f32, @floatFromInt(dot.width())) / 2, t.text);
                    }
                } else checkBox(c, s, t, box, w.checked, w.hot, focused and u.cues);
                u.textMid(c, f, w.rect, box.right + s.px(Theme.gap), w.value(), t.text);
                if (!w.enabled) c.blend(w.rect, bg, 140);
            },
            .field => {
                c.fill(w.rect, bg);
                c.fillRound(w.rect, rad, t.field);
                c.frameRound(w.rect, rad, @floatFromInt(s.line(1)), if (focused) t.focus else t.border);
                const ink = if (w.enabled) t.text else t.text_dim;
                const inner = w.rect.inset(s.px(2));
                var buf: [1024]u8 = undefined;
                const caret_x = f.measure(u.shownTo(w, 0, w.caret, &buf));
                const room = inner.width() - s.px(12);
                const scroll = @max(0, caret_x - room);
                const x0 = inner.left + s.px(6) - scroll;
                var tb: [1024]u8 = undefined;
                const all = u.shownTo(w, 0, w.len, &tb);
                if (focused and w.lo() != w.hi()) {
                    const sx = x0 + f.measure(u.shownTo(w, 0, w.lo(), &buf));
                    const ex = x0 + f.measure(u.shownTo(w, 0, w.hi(), &buf));
                    const sel = Rect{ .left = @max(sx, inner.left), .top = inner.top + s.px(3), .right = @min(ex, inner.right), .bottom = inner.bottom - s.px(3) };
                    c.fill(sel, t.selection);
                    u.textMid(c, f, .{ .left = inner.left, .top = inner.top, .right = sel.left, .bottom = inner.bottom }, x0, all, ink);
                    u.textMid(c, f, sel, x0, all, t.selection_text);
                    u.textMid(c, f, .{ .left = sel.right, .top = inner.top, .right = inner.right, .bottom = inner.bottom }, x0, all, ink);
                } else u.textMid(c, f, inner, x0, all, ink);
                if (focused and u.blink and w.lo() == w.hi()) {
                    const cx = x0 + caret_x;
                    c.fill(.{ .left = cx, .top = inner.top + s.px(4), .right = cx + s.line(1), .bottom = inner.bottom - s.px(4) }, t.text);
                }
            },
            .spin => {
                // a field, the arrows at its right over it:
                var fw = w.*;
                fw.kind = .field;
                u.drawOne(c, &fw, focused);
                const ar = spinArrows(w.rect, s);
                const mid = ar.top + @divFloor(ar.height(), 2);
                c.fill(ar.inset(s.line(1)), t.field);
                c.fill(.{ .left = ar.left, .top = ar.top + s.px(4), .right = ar.left + s.line(1), .bottom = ar.bottom - s.px(4) }, t.border);
                const dim = gdi.mix(t.field, t.text_dim, 120);
                const cx = ar.left + @divFloor(ar.width(), 2);
                chevronUp(c, s, cx, ar.top + @divFloor(mid - ar.top, 2) + s.px(1), if (w.enabled and w.pos < w.max) t.text else dim);
                chevron(c, s, cx, mid + @divFloor(ar.bottom - mid, 2) - s.px(1), if (w.enabled and w.pos > w.min) t.text else dim);
            },
            .ipv4 => {
                c.fill(w.rect, bg);
                c.fillRound(w.rect, rad, t.field);
                c.frameRound(w.rect, rad, @floatFromInt(s.line(1)), if (focused) t.focus else t.border);
                const ink = if (w.enabled) t.text else t.text_dim;
                const inner = w.rect.inset(s.px(2));
                const q = @divFloor(inner.width(), 4);
                for (0..4) |k| {
                    const cell = Rect{ .left = inner.left + @as(i32, @intCast(k)) * q, .top = inner.top, .right = inner.left + @as(i32, @intCast(k + 1)) * q, .bottom = inner.bottom };
                    const o = w.octet(k);
                    const tw = f.measure(o);
                    const x = cell.left + @divFloor(q - tw, 2);
                    const here = focused and k == w.caret;
                    if (here and w.anchor == 1 and o.len > 0) {
                        const sel = Rect{ .left = x - s.px(2), .top = inner.top + s.px(3), .right = x + tw + s.px(2), .bottom = inner.bottom - s.px(3) };
                        c.fill(sel, t.selection);
                        u.textMid(c, f, cell, x, o, t.selection_text);
                    } else u.textMid(c, f, cell, x, o, ink);
                    // the caret at the part's end (an empty one's
                    // selection shows none: the caret then):
                    if (here and (w.anchor != 1 or o.len == 0) and u.blink) {
                        const cx = x + tw;
                        c.fill(.{ .left = cx, .top = inner.top + s.px(4), .right = cx + s.line(1), .bottom = inner.bottom - s.px(4) }, t.text);
                    }
                    // the dots drawn, square on the baseline (a 12 px
                    // font's period is too faint):
                    if (k < 3) {
                        const d = @max(2, s.px(2));
                        const base = inner.top + @divFloor(inner.height() - (f.ascent + f.descent), 2) + f.ascent;
                        c.fill(Rect.xywh(cell.right - @divFloor(d, 2), base - d, d, d), ink);
                    }
                }
            },
            .slider => {
                c.fill(w.rect, bg);
                const track = u.sliderTrack(w);
                const th = s.px(4);
                const ty = w.rect.top + @divFloor(w.rect.height() - th, 2);
                const tr: f32 = @floatFromInt(@divFloor(th, 2));
                c.fillRound(.{ .left = track.left, .top = ty, .right = track.right, .bottom = ty + th }, tr, t.face);
                const x = u.sliderX(w);
                const done = if (w.enabled) t.default_face else t.border;
                if (x > track.left) c.fillRound(.{ .left = track.left, .top = ty, .right = x, .bottom = ty + th }, tr, done);
                const d = s.px(Theme.check_size);
                const knob = Rect.xywh(x - @divFloor(d, 2), w.rect.top + @divFloor(w.rect.height() - d, 2), d, d);
                const kr = @as(f32, @floatFromInt(d)) / 2;
                const face = if (!w.enabled) t.face else if (u.sliding != null or w.hot) t.button_hover else t.face;
                c.fillRound(knob, kr, face);
                c.frameRound(knob, kr, @floatFromInt(s.line(1)), if (focused and u.cues) t.focus else t.border);
            },
            .list => u.drawList(c, w, focused),
            .text => u.drawText(c, w, focused),
            .date, .time => u.drawStamp(c, w, focused),
            .dropdown => {
                c.fill(w.rect, bg);
                const face = if (w.open) t.button_pressed else if (w.hot) t.button_hover else t.face;
                c.fillRound(w.rect, rad, face);
                c.frameRound(w.rect, rad, @floatFromInt(s.line(1)), if (focused and u.cues) t.focus else gdi.mix(t.border, face, 100));
                const ink = if (w.enabled) t.text else t.text_dim;
                const aw = s.px(17);
                u.textMid(c, f, .{ .left = w.rect.left, .top = w.rect.top, .right = w.rect.right - aw, .bottom = w.rect.bottom }, w.rect.left + s.px(6), w.choice(), ink);
                chevron(c, s, w.rect.right - @divFloor(aw, 2), w.rect.top + @divFloor(w.rect.height(), 2), ink);
            },
            .progress => {
                c.fill(w.rect, bg);
                const span: f32 = @floatFromInt(@max(1, w.max - w.min));
                const p: f32 = @floatFromInt(std.math.clamp(w.pos, w.min, w.max) - w.min);
                u.progressBar(c, w.rect, p / span, w.enabled);
            },
            .tabs => {
                c.fill(w.rect, bg);
                c.fill(.{ .left = w.rect.left, .top = w.rect.bottom - s.line(1), .right = w.rect.right, .bottom = w.rect.bottom }, t.border);
                for (w.items, 0..) |item, k| {
                    const r = u.tabRect(w, k) orelse break;
                    const on = w.sel == k;
                    if (w.hot_row == k and !on) c.fillRound(r.inset(s.px(2)), rad, t.face_hover);
                    const tf = u.font(Theme.text_size, if (on) 600 else u.t.text_weight) orelse f;
                    u.textMid(c, tf, r, r.left + @divFloor(r.width() - tf.measure(item), 2), item, if (on) t.text else t.text_dim);
                    if (on) c.fill(.{ .left = r.left + s.px(4), .top = r.bottom - s.px(2), .right = r.right - s.px(4), .bottom = r.bottom }, t.default_face);
                    if (on and focused and u.cues) c.frameRound(r.inset(s.px(1)), rad, @floatFromInt(s.line(1)), t.focus);
                }
            },
        }
    }

    // A progress bar in r, done of 1 (the progress widget's; programs
    // drawing one in their own parts)
    pub fn progressBar(u: *Ui, c: *gdi.Canvas, r: Rect, done: f32, enabled: bool) void {
        const t = u.t;
        const s = u.s;
        const rad: f32 = @as(f32, @floatFromInt(@min(r.height(), s.px(8)))) / 2;
        c.fillRound(r, rad, t.field);
        const inner = r.inset(s.line(1));
        const w: i32 = @intFromFloat(@as(f32, @floatFromInt(inner.width())) * std.math.clamp(done, 0, 1));
        if (w > 0) c.fillRound(.{ .left = inner.left, .top = inner.top, .right = inner.left + @max(w, inner.height()), .bottom = inner.bottom }, rad, if (enabled) t.default_face else t.border);
        c.frameRound(r, rad, @floatFromInt(s.line(1)), t.border);
    }

    fn rowH(u: *Ui) i32 {
        return u.s.px(Theme.row_height);
    }

    // A list's row to row: a flat one's (a panel's pages or places)
    // 2 apart
    fn pitch(u: *Ui, w: *const Widget) i32 {
        return u.rowH() + if (w.flat) u.s.px(2) else 0;
    }

    // LISTS: a header (columns with titles), the rows, a scroll bar
    // when they don't fit

    const ListGeo = struct { header: Rect, rows: Rect, bar: ?Rect, shown: usize };

    fn listGeo(u: *Ui, w: *const Widget, n: usize) ListGeo {
        const s = u.s;
        const inner = w.rect.inset(s.line(1));
        var titled = false;
        for (w.columns) |col| {
            if (col.title.len > 0) titled = true;
        }
        // a header as Win32 list views' (USER.ZDL): the font's height and 8
        const hh: i32 = if (!titled) 0 else if (u.ui()) |f| f.height() + s.px(8) else u.rowH() + s.px(3);
        var rows = Rect{ .left = inner.left, .top = inner.top + hh, .right = inner.right, .bottom = inner.bottom };
        const shown: usize = @intCast(@max(1, @divFloor(rows.height(), u.pitch(w))));
        var br: ?Rect = null;
        if (n > shown) {
            const th = bar.thickness(s);
            br = .{ .left = rows.right - th, .top = rows.top, .right = rows.right, .bottom = rows.bottom };
            rows.right -= th;
        }
        return .{ .header = .{ .left = inner.left, .top = inner.top, .right = inner.right, .bottom = inner.top + hh }, .rows = rows, .bar = br, .shown = shown };
    }

    // Column k from left to right (none: all of it)
    fn colSpan(u: *Ui, w: *const Widget, left: i32, right: i32, k: usize) [2]i32 {
        if (w.columns.len == 0) return .{ left, right };
        var fixed: i32 = 0;
        for (w.columns) |col| fixed += u.s.px(col.width);
        const rest = @max(0, right - left - fixed);
        var x = left;
        for (w.columns, 0..) |col, j| {
            const wd = if (col.width > 0) u.s.px(col.width) else rest;
            if (j == k) return .{ x, @min(right, x + wd) };
            x += wd;
        }
        return .{ x, x };
    }

    fn drawList(u: *Ui, canvas: *gdi.Canvas, w: *Widget, focused: bool) void {
        const t = u.t;
        const s = u.s;
        const f = u.ui() orelse return;
        const n = w.rows();
        const g = u.listGeo(w, n);
        const back = if (w.flat) t.background else t.list;
        const rad: f32 = @floatFromInt(s.px(Theme.radius));
        if (!w.flat) {
            canvas.fill(w.rect, back);
            canvas.frame(w.rect, s.line(1), if (focused and u.cues) t.focus else t.border);
        }
        if (g.header.height() > 0) {
            canvas.fill(g.header, t.background);
            canvas.fill(.{ .left = g.header.left, .top = g.header.bottom - s.line(1), .right = g.header.right, .bottom = g.header.bottom }, t.border);
            for (w.columns, 0..) |col, k| {
                const sp = u.colSpan(w, g.rows.left, g.rows.right, k);
                const cell = Rect{ .left = sp[0], .top = g.header.top, .right = sp[1], .bottom = g.header.bottom - s.line(1) };
                var tb: [96]u8 = undefined;
                const title = if (w.sort == k) std.fmt.bufPrint(&tb, "{s} {s}", .{ col.title, if (w.descending) "\u{2193}" else "\u{2191}" }) catch col.title else col.title;
                const tw = f.measure(title);
                const x = if (col.right) cell.right - s.px(6) - tw else cell.left + s.px(6);
                u.textMid(canvas, f, cell, x, title, t.text);
                if (k + 1 < w.columns.len) canvas.fill(.{ .left = cell.right - s.line(1), .top = g.header.top + s.px(5), .right = cell.right, .bottom = g.header.bottom - s.px(5) }, t.border);
            }
        }
        const src = w.source orelse return;
        const rh = u.rowH();
        const step = u.pitch(w);
        const ncol = @max(1, w.columns.len);
        var buf: [512]u8 = undefined;
        // clip a partly visible last row to the list:
        var part = gdi.Region.init(a);
        defer part.deinit();
        for (canvas.clips()) |q| part.add(q.intersect(g.rows)) catch return;
        var cut = gdi.Canvas.init(canvas.surface, &part);
        const c = &cut;
        var r = w.top;
        while (r < n and r < w.top + g.shown + 1) : (r += 1) {
            const y = g.rows.top + @as(i32, @intCast(r - w.top)) * step;
            if (y >= g.rows.bottom) break;
            const row = Rect{ .left = g.rows.left, .top = y, .right = g.rows.right, .bottom = y + rh };
            const marked = if (src.marked) |m| m(src.ctx, r) else false;
            const selected = marked or w.sel == r;
            // a flat list's (a panel's pages or places): rounded
            const sel_ink = selected and (focused or w.flat);
            if (w.flat) {
                if (selected) c.fillRound(row, rad, t.selection) else if (w.hot_row == r) c.fillRound(row, rad, flatHover(t));
                if (selected and focused and u.cues) c.frameRound(row, rad, @floatFromInt(s.line(1)), t.focus);
            } else if (selected) {
                c.fill(row, if (focused) t.selection else gdi.mix(back, t.text, 40));
            } else if (w.hot_row == r) c.fill(row, gdi.mix(back, t.text, 18));
            const ink = if (sel_ink) t.selection_text else if (!w.enabled) t.text_dim else t.text;
            for (0..ncol) |k| {
                const sp = u.colSpan(w, row.left, row.right, k);
                const cell = Rect{ .left = sp[0], .top = row.top, .right = sp[1], .bottom = row.bottom };
                var tl = cell.left + s.px(6);
                if (k == 0) if (src.checked) |chf| {
                    const box = rowCheck(s, cell.left, y, rh);
                    checkBox(c, s, t, box, chf(src.ctx, r), w.hot_row == r and w.hot_check, false);
                    tl = box.right + s.px(2);
                };
                if (k == 0) if (src.icon) |icf| if (icf(src.ctx, r)) |kind| {
                    const isz = rh - s.px(4);
                    gdi.icons.draw(c, t, kind, Rect.xywh(tl - s.px(2), y + @divFloor(rh - isz, 2), isz, isz), false);
                    tl = tl - s.px(2) + isz + s.px(6);
                };
                const text = src.cell(src.ctx, r, k, &buf);
                const right = k < w.columns.len and w.columns[k].right;
                const tx = if (right) cell.right - s.px(6) - f.measure(text) else tl;
                u.textMid(c, f, .{ .left = cell.left, .top = cell.top, .right = cell.right - s.px(2), .bottom = cell.bottom }, tx, text, if (k == 0 or sel_ink) ink else t.text_dim);
            }
        }
        if (g.bar) |br| bar.draw(canvas, br, true, listBar(n, g.shown, w.top), .none, .none, t, s);
    }

    // On row r's check box (a little round it too)
    fn onCheck(u: *Ui, w: *Widget, r: usize, x: i32, y: i32) bool {
        const src = w.source orelse return false;
        if (src.checked == null or r < w.top) return false;
        const g = u.listGeo(w, w.rows());
        const top = g.rows.top + @as(i32, @intCast(r - w.top)) * u.pitch(w);
        const left = u.colSpan(w, g.rows.left, g.rows.right, 0)[0];
        return rowCheck(u.s, left, top, u.rowH()).inset(-u.s.px(3)).contains(x, y);
    }

    // Row r's box flipped by the program
    fn toggleRow(u: *Ui, i: usize, r: usize) Result {
        const w = u.get(i);
        const src = w.source orelse return .none;
        const f = src.toggle orelse return .none;
        f(src.ctx, r);
        w.sel = r;
        u.reveal(w, r);
        return .{ .changed = i };
    }

    // List i's row r selected (null: none) and in view
    pub fn select(u: *Ui, i: usize, r: ?usize) void {
        const w = u.get(i);
        w.sel = r;
        if (r) |k| u.reveal(w, k);
    }

    // Row r in view
    fn reveal(u: *Ui, w: *Widget, r: usize) void {
        const g = u.listGeo(w, w.rows());
        if (r < w.top) w.top = r;
        if (r >= w.top + g.shown) w.top = r + 1 - g.shown;
    }

    fn scrollList(u: *Ui, w: *Widget, top: isize) void {
        const n = w.rows();
        const g = u.listGeo(w, n);
        const room: isize = @intCast(n -| g.shown);
        w.top = @intCast(std.math.clamp(top, 0, room));
    }

    // The row at y, null none
    fn rowAt(u: *Ui, w: *const Widget, x: i32, y: i32) ?usize {
        const n = w.rows();
        const g = u.listGeo(w, n);
        if (!g.rows.contains(x, y)) return null;
        const r = w.top + @as(usize, @intCast(@divFloor(y - g.rows.top, u.pitch(w))));
        return if (r < n) r else null;
    }

    // The header's column at x, null none (or no header)
    fn headerAt(u: *Ui, w: *const Widget, x: i32, y: i32) ?usize {
        const g = u.listGeo(w, w.rows());
        if (!g.header.contains(x, y)) return null;
        for (0..w.columns.len) |k| {
            const sp = u.colSpan(w, g.rows.left, g.rows.right, k);
            if (x >= sp[0] and x < sp[1]) return k;
        }
        return null;
    }

    // A list's selection moved to r (Shift, Ctrl: u.mods for the program)
    fn selectRow(u: *Ui, i: usize, r: usize) Result {
        const w = u.get(i);
        w.sel = r;
        u.reveal(w, r);
        return .{ .changed = i };
    }

    // The next row from the selection whose text starts with cp
    fn typeAhead(u: *Ui, i: usize, cp: u32) Result {
        const w = u.get(i);
        const src = w.source orelse return .none;
        const n = w.rows();
        if (n == 0 or cp >= 0x80) return .none;
        if (cp == ' ' and src.toggle != null) return .none; // Space: the box
        const start = if (w.sel) |s| s + 1 else 0;
        var buf: [256]u8 = undefined;
        for (0..n) |k| {
            const r = (start + k) % n;
            const t = src.cell(src.ctx, r, 0, &buf);
            if (t.len > 0 and std.ascii.toLower(t[0]) == std.ascii.toLower(@intCast(cp))) return u.selectRow(i, r);
        }
        return .none;
    }

    // DATES AND TIMES: three parts and their separators ("2026-11-26",
    // "14:05:00"), a button at the right (a date's calendar, a time's
    // spin)

    fn stampButton(u: *Ui, w: *const Widget) Rect {
        return .{ .left = w.rect.right - u.s.px(17), .top = w.rect.top, .right = w.rect.right, .bottom = w.rect.bottom };
    }

    // Part k's text (two digits, a year four)
    fn stampText(w: *const Widget, k: usize, buf: *[8]u8) []const u8 {
        const v = w.stamp[w.stampIndex(k)];
        const wide: usize = if (w.kind == .date and k == 0) 4 else 2;
        return std.fmt.bufPrint(buf, "{d:0>[1]}", .{ v, wide }) catch "";
    }

    // Each part's left and width from the field's text start
    fn stampParts(u: *Ui, w: *const Widget, f: *gdi.Font) [3][2]i32 {
        const sep = if (w.kind == .date) "-" else ":";
        var out: [3][2]i32 = undefined;
        var x = w.rect.left + u.s.px(2) + u.s.px(6);
        for (0..3) |k| {
            var b: [8]u8 = undefined;
            const wd = f.measure(stampText(w, k, &b));
            out[k] = .{ x, wd };
            x += wd + f.measure(sep);
        }
        return out;
    }

    fn drawStamp(u: *Ui, c: *gdi.Canvas, w: *Widget, focused: bool) void {
        const t = u.t;
        const s = u.s;
        const f = u.ui() orelse return;
        const rad: f32 = @floatFromInt(s.px(Theme.radius));
        c.fill(w.rect, t.background);
        c.fillRound(w.rect, rad, t.field);
        c.frameRound(w.rect, rad, @floatFromInt(s.line(1)), if (focused) t.focus else t.border);
        const ink = if (w.enabled) t.text else t.text_dim;
        const inner = w.rect.inset(s.px(2));
        const parts = u.stampParts(w, f);
        const sep = if (w.kind == .date) "-" else ":";
        for (0..3) |k| {
            var b: [8]u8 = undefined;
            const txt = stampText(w, k, &b);
            const x = parts[k][0];
            if (focused and w.caret == k) {
                const sel = Rect{ .left = x - s.px(1), .top = inner.top + s.px(3), .right = x + parts[k][1] + s.px(1), .bottom = inner.bottom - s.px(3) };
                c.fill(sel, t.selection);
                u.textMid(c, f, inner, x, txt, t.selection_text);
            } else u.textMid(c, f, inner, x, txt, ink);
            if (k < 2) u.textMid(c, f, inner, x + parts[k][1], sep, ink);
        }
        const b = u.stampButton(w);
        const mid = b.left + @divFloor(b.width(), 2);
        if (w.kind == .date) {
            chevron(c, s, mid, b.top + @divFloor(b.height(), 2), ink);
        } else {
            chevronUp(c, s, mid, b.top + @divFloor(b.height(), 3), ink);
            chevron(c, s, mid, b.top + @divFloor(b.height() * 2, 3), ink);
        }
    }

    fn stampPartAt(u: *Ui, w: *const Widget, x: i32) usize {
        const f = u.ui() orelse return 0;
        const parts = u.stampParts(w, f);
        if (x < parts[1][0]) return 0;
        if (x < parts[2][0]) return 1;
        return 2;
    }

    // Part k of a date or time by d, round (a day within its month)
    fn stampStep(w: *Widget, k: usize, d: i32) void {
        const i = w.stampIndex(k);
        const r = partRange(w.stamp, i);
        const span: i32 = @as(i32, r[1]) - r[0] + 1;
        const v = @mod(@as(i32, w.stamp[i]) - r[0] + d, span) + r[0];
        w.stamp[i] = @intCast(v);
        fixStamp(&w.stamp);
        w.anchor = 0;
    }

    // Digits into the part in hand: on to the next once it is whole
    fn stampChar(u: *Ui, i: usize, cp: u32) Result {
        const w = u.get(i);
        if (cp < '0' or cp > '9') {
            // a separator: the next part
            if ((cp == '-' or cp == ':' or cp == '.' or cp == '/' or cp == ' ') and w.caret < 2) {
                fixStamp(&w.stamp);
                w.caret += 1;
                w.anchor = 0;
                return .redraw;
            }
            return .none;
        }
        const d: u16 = @intCast(cp - '0');
        const k = @min(w.caret, 2);
        const idx = w.stampIndex(k);
        const wide: usize = if (idx == 0) 4 else 2;
        const v: u16 = if (w.anchor == 0) d else w.stamp[idx] *| 10 +| d;
        w.stamp[idx] = v;
        w.anchor += 1;
        const max = partRange(w.stamp, idx)[1];
        // whole, or no more digit could fit:
        if (w.anchor >= wide or (idx != 0 and v * 10 > max)) {
            fixStamp(&w.stamp);
            w.anchor = 0;
            if (w.caret < 2) w.caret += 1;
        }
        return .{ .changed = i };
    }

    fn stampKey(u: *Ui, i: usize, code: u32, alt: bool) Result {
        const w = u.get(i);
        switch (code) {
            0xE04B, 0xE04D => {
                fixStamp(&w.stamp);
                w.anchor = 0;
                if (code == 0xE04B and w.caret > 0) w.caret -= 1;
                if (code == 0xE04D and w.caret < 2) w.caret += 1;
                return .redraw;
            },
            0xE048, 0xE050 => {
                if (w.kind == .date and alt and code == 0xE050) return u.openCalendar(w);
                fixStamp(&w.stamp);
                stampStep(w, @min(w.caret, 2), if (code == 0xE048) 1 else -1);
                return .{ .changed = i };
            },
            0x39, 0x3E => if (w.kind == .date) return u.openCalendar(w),
            else => {},
        }
        return .none;
    }

    // A CALENDAR under a date (above without room): its month, the
    // arrows to the others, the days in weeks from Monday

    fn openCalendar(u: *Ui, w: *Widget) Result {
        fixStamp(&w.stamp);
        w.anchor = 0;
        w.open = true;
        w.hot_row = null;
        _ = u;
        return .redraw;
    }

    const cal_cell = 28; // logical
    const cal_head = 30;
    const cal_days = 20; // the days' initials
    const cal_row = 24;

    fn calRect(u: *Ui, w: *const Widget) Rect {
        const s = u.s;
        const wd = 7 * s.px(cal_cell) + 2 * s.px(6);
        const h = s.px(cal_head + cal_days + 6 * cal_row) + 2 * s.px(6);
        var left = w.rect.left;
        if (left + wd > u.bounds.right) left = @max(u.bounds.left, u.bounds.right - wd);
        const below = Rect.xywh(left, w.rect.bottom + s.px(2), wd, h);
        if (below.bottom <= u.bounds.bottom or w.rect.top - h - s.px(2) < u.bounds.top) return below;
        return Rect.xywh(left, w.rect.top - s.px(2) - h, wd, h);
    }

    fn calHit(u: *Ui, w: *const Widget, x: i32, y: i32) CalHit {
        const s = u.s;
        const r = u.calRect(w);
        if (!r.contains(x, y)) return .none;
        const in = r.inset(s.px(6));
        if (y < in.top + s.px(cal_head)) {
            if (x < in.left + s.px(cal_cell)) return .prev;
            if (x >= in.right - s.px(cal_cell)) return .next;
            return .none;
        }
        const gy = in.top + s.px(cal_head + cal_days);
        if (y < gy or x < in.left) return .none;
        const col: u16 = @intCast(@min(6, @divFloor(x - in.left, s.px(cal_cell))));
        const row: u16 = @intCast(@divFloor(y - gy, s.px(cal_row)));
        const first = weekday(w.stamp[0], w.stamp[1], 1);
        const n = row * 7 + col;
        if (n < first) return .none;
        const day = n - first + 1;
        return if (day <= daysIn(w.stamp[0], w.stamp[1])) .{ .day = day } else .none;
    }

    // The month by d (the day kept within it)
    fn calMonth(w: *Widget, d: i32) void {
        var m: i32 = @as(i32, w.stamp[1]) - 1 + d;
        var y: i32 = w.stamp[0];
        y += @divFloor(m, 12);
        m = @mod(m, 12);
        if (y < 1980 or y > 2107) return;
        w.stamp[0] = @intCast(y);
        w.stamp[1] = @intCast(m + 1);
        fixStamp(&w.stamp);
    }

    fn drawCalendar(u: *Ui, c: *gdi.Canvas, w: *Widget) void {
        const t = u.t;
        const s = u.s;
        const f = u.ui() orelse return;
        const bf = u.font(Theme.text_size, 600) orelse f;
        const r = u.calRect(w);
        const rad: f32 = @floatFromInt(s.px(Theme.radius));
        c.fillRound(r, rad, t.field);
        c.frameRound(r, rad, @floatFromInt(s.line(1)), t.border);
        const in = r.inset(s.px(6));
        // the month, its arrows
        const head = Rect{ .left = in.left, .top = in.top, .right = in.right, .bottom = in.top + s.px(cal_head) };
        var tb: [32]u8 = undefined;
        const title = std.fmt.bufPrint(&tb, "{s} {d}", .{ month_names[w.stamp[1] - 1], w.stamp[0] }) catch "";
        u.textMid(c, bf, head, head.left + @divFloor(head.width() - bf.measure(title), 2), title, t.text);
        const cy = head.top + @divFloor(head.height(), 2);
        chevronSide(c, s, head.left + @divFloor(s.px(cal_cell), 2), cy, false, t.text);
        chevronSide(c, s, head.right - @divFloor(s.px(cal_cell), 2), cy, true, t.text);
        // the days' initials
        for (day_initials, 0..) |d, k| {
            const cell = Rect.xywh(in.left + @as(i32, @intCast(k)) * s.px(cal_cell), head.bottom, s.px(cal_cell), s.px(cal_days));
            u.textMid(c, f, cell, cell.left + @divFloor(cell.width() - f.measure(d), 2), d, t.text_dim);
        }
        // the days
        const first = weekday(w.stamp[0], w.stamp[1], 1);
        const gy = head.bottom + s.px(cal_days);
        var day: u16 = 1;
        while (day <= daysIn(w.stamp[0], w.stamp[1])) : (day += 1) {
            const n = first + day - 1;
            const cell = Rect.xywh(in.left + @as(i32, n % 7) * s.px(cal_cell), gy + @as(i32, n / 7) * s.px(cal_row), s.px(cal_cell), s.px(cal_row));
            const on = day == w.stamp[2];
            const hot = w.hot_row == day;
            if (on) c.fillRound(cell.inset(s.px(1)), rad, t.selection) else if (hot) c.fillRound(cell.inset(s.px(1)), rad, t.face_hover);
            var db: [4]u8 = undefined;
            const txt = std.fmt.bufPrint(&db, "{d}", .{day}) catch "";
            u.textMid(c, f, cell, cell.left + @divFloor(cell.width() - f.measure(txt), 2), txt, if (on) t.selection_text else t.text);
        }
    }

    // DROPDOWNS: the list under the field (above when there's no room)

    fn dropRect(u: *Ui, w: *const Widget) Rect {
        const shown: i32 = @intCast(@min(w.items.len, drop_rows));
        const h = shown * u.rowH() + 2 * u.s.line(1);
        const below = Rect{ .left = w.rect.left, .top = w.rect.bottom + u.s.px(2), .right = w.rect.right, .bottom = w.rect.bottom + u.s.px(2) + h };
        if (below.bottom <= u.bounds.bottom or w.rect.top - h - u.s.px(2) < u.bounds.top) return below;
        return .{ .left = w.rect.left, .top = w.rect.top - u.s.px(2) - h, .right = w.rect.right, .bottom = w.rect.top - u.s.px(2) };
    }

    fn dropRowAt(u: *Ui, w: *const Widget, x: i32, y: i32) ?usize {
        var r = u.dropRect(w).inset(u.s.line(1));
        if (w.items.len > drop_rows) r.right -= bar.thickness(u.s);
        if (!r.contains(x, y)) return null;
        const k = w.top + @as(usize, @intCast(@divFloor(y - r.top, u.rowH())));
        return if (k < w.items.len) k else null;
    }

    fn drawDrop(u: *Ui, c: *gdi.Canvas, w: *Widget) void {
        const t = u.t;
        const s = u.s;
        const f = u.ui() orelse return;
        const r = u.dropRect(w);
        c.fill(r, t.field);
        c.frame(r, s.line(1), t.border);
        const inner = r.inset(s.line(1));
        const n = w.items.len;
        const shown = @min(n, drop_rows);
        var rows = inner;
        if (n > shown) rows.right -= bar.thickness(s);
        const rh = u.rowH();
        var k = w.top;
        while (k < n and k < w.top + shown) : (k += 1) {
            const row = Rect{ .left = rows.left, .top = rows.top + @as(i32, @intCast(k - w.top)) * rh, .right = rows.right, .bottom = rows.top + @as(i32, @intCast(k - w.top + 1)) * rh };
            const hot = w.hot_row == k;
            if (hot) c.fill(row, t.selection) else if (w.sel == k) c.fill(row, gdi.mix(t.field, t.text, 30));
            u.textMid(c, f, row, row.left + s.px(6), w.items[k], if (hot) t.selection_text else t.text);
        }
        if (n > shown) bar.draw(c, .{ .left = rows.right, .top = rows.top, .right = inner.right, .bottom = inner.bottom }, true, listBar(n, shown, w.top), .none, .none, t, s);
    }

    fn openDrop(u: *Ui, w: *Widget, on: bool) void {
        _ = u;
        w.open = on;
        if (!on) return;
        w.hot_row = w.sel;
        const k = w.sel orelse 0;
        if (k < w.top or k >= w.top + drop_rows) w.top = k -| (drop_rows - 1);
    }

    // The open dropdown, if one is
    pub fn opened(u: *Ui) ?usize {
        for (u.widgets.items, 0..) |w, i| {
            if ((w.kind == .dropdown or w.kind == .date) and w.open) return i;
        }
        return null;
    }

    // TABS: side by side from the left, each its text's width

    fn tabRect(u: *Ui, w: *const Widget, k: usize) ?Rect {
        const f = u.font(Theme.text_size, 600) orelse return null;
        var x = w.rect.left;
        for (w.items, 0..) |item, j| {
            const wd = f.measure(item) + 2 * u.s.px(12);
            if (j == k) return .{ .left = x, .top = w.rect.top, .right = @min(x + wd, w.rect.right), .bottom = w.rect.bottom };
            x += wd;
        }
        return null;
    }

    fn tabAt(u: *Ui, w: *const Widget, x: i32, y: i32) ?usize {
        for (0..w.items.len) |k| {
            if (u.tabRect(w, k)) |r| if (r.contains(x, y)) return k;
        }
        return null;
    }

    // TOOLTIPS: under the widget (above at the window's bottom)

    fn drawTip(u: *Ui, c: *gdi.Canvas) void {
        if (!u.tip_on) return;
        const i = u.hover orelse return;
        const w = u.get(i);
        const tip = w.tipText();
        if (tip.len == 0 or !w.visible) return;
        u.tipAt(c, w.rect, tip);
    }

    // A tooltip under r (above it at the bottom), within the window
    pub fn tipAt(u: *Ui, c: *gdi.Canvas, anchor: Rect, tip: []const u8) void {
        const t = u.t;
        const s = u.s;
        const f = u.font(Theme.small_size, t.text_weight) orelse return;
        const pad = s.px(6);
        const tw = f.measure(tip) + 2 * pad;
        const th = f.ascent + f.descent + 2 * s.px(4);
        const b = c.surface.bounds();
        var y = anchor.bottom + s.px(4);
        if (y + th > b.bottom) y = anchor.top - th - s.px(4);
        const x = std.math.clamp(anchor.left, b.left, @max(b.left, b.right - tw));
        const r = Rect.xywh(x, y, tw, th);
        const rad: f32 = @floatFromInt(s.px(Theme.radius));
        c.fillRound(r, rad, t.panel);
        c.frameRound(r, rad, @floatFromInt(s.line(1)), t.border);
        u.textMid(c, f, r, r.left + pad, tip, t.text);
    }

    // MULTI-LINE TEXT: wrapped at words to its width, a scroll bar
    // when its lines don't fit; read-only: selected and copied only

    const TextGeo = struct { area: Rect, bar: ?Rect, shown: usize, line: i32 };

    // Where each line starts (out), wrapped to width
    fn wrapText(f: *gdi.Font, t: []const u8, width: i32, out: *std.ArrayListUnmanaged(usize)) void {
        out.clearRetainingCapacity();
        var start: usize = 0;
        while (true) {
            out.append(a, start) catch return;
            const nl = std.mem.indexOfScalarPos(u8, t, start, '\n') orelse t.len;
            var end = nl;
            if (f.measure(t[start..nl]) > width) {
                // the last space that fits, else as much as fits:
                var cut: ?usize = null;
                var k = start;
                while (k < nl) : (k = nextCp(t, k)) {
                    if (t[k] == ' ' and k > start) {
                        if (f.measure(t[start..k]) > width) break;
                        cut = k + 1;
                    }
                }
                if (cut == null) {
                    var m = nextCp(t, start);
                    while (m < nl and f.measure(t[start..nextCp(t, m)]) <= width) m = nextCp(t, m);
                    cut = m;
                }
                end = cut.?;
            }
            if (end == nl) {
                if (nl >= t.len) break;
                start = nl + 1;
            } else start = end;
        }
    }

    fn textGeo(u: *Ui, w: *const Widget, f: *gdi.Font, starts: *std.ArrayListUnmanaged(usize)) TextGeo {
        const s = u.s;
        const area = w.rect.inset(s.px(4));
        const shown: usize = @intCast(@max(1, @divFloor(area.height(), f.line)));
        wrapText(f, w.bodyText(), area.width(), starts);
        if (starts.items.len <= shown) return .{ .area = area, .bar = null, .shown = shown, .line = f.line };
        const th = bar.thickness(s);
        const br = Rect{ .left = w.rect.right - s.line(1) - th, .top = w.rect.top + s.line(1), .right = w.rect.right - s.line(1), .bottom = w.rect.bottom - s.line(1) };
        const narrow = Rect{ .left = area.left, .top = area.top, .right = br.left - s.px(2), .bottom = area.bottom };
        wrapText(f, w.bodyText(), narrow.width(), starts);
        return .{ .area = narrow, .bar = br, .shown = shown, .line = f.line };
    }

    // Line li's end (without its newline)
    fn lineEnd(t: []const u8, starts: []const usize, li: usize) usize {
        if (li + 1 >= starts.len) return t.len;
        const next = starts[li + 1];
        return if (next > 0 and t[next - 1] == '\n') next - 1 else next;
    }

    fn lineOf(starts: []const usize, p: usize) usize {
        var li: usize = 0;
        while (li + 1 < starts.len and starts[li + 1] <= p) li += 1;
        return li;
    }

    fn drawText(u: *Ui, c: *gdi.Canvas, w: *Widget, focused: bool) void {
        const t = u.t;
        const s = u.s;
        const f = u.ui() orelse return;
        c.fill(w.rect, t.field);
        c.frame(w.rect, s.line(1), if (focused and !w.read_only) t.focus else t.border);
        var starts: std.ArrayListUnmanaged(usize) = .empty;
        defer starts.deinit(a);
        const g = u.textGeo(w, f, &starts);
        const body = w.bodyText();
        w.top = @min(w.top, starts.items.len -| g.shown);
        const ink = if (w.enabled) t.text else t.text_dim;
        var li = w.top;
        while (li < starts.items.len and li < w.top + g.shown) : (li += 1) {
            const ls = starts.items[li];
            const le = lineEnd(body, starts.items, li);
            const y = g.area.top + @as(i32, @intCast(li - w.top)) * g.line;
            const row = Rect{ .left = g.area.left, .top = y, .right = g.area.right, .bottom = y + g.line };
            const lo = @max(w.lo(), ls);
            const hi = @min(w.hi(), le);
            if (focused and w.lo() != w.hi() and lo <= hi and (lo < hi or (w.hi() > le and w.lo() <= le))) {
                const sx = g.area.left + f.measure(body[ls..lo]);
                const ex = g.area.left + f.measure(body[ls..hi]) + (if (w.hi() > le) s.px(4) else 0);
                c.fill(.{ .left = sx, .top = y, .right = @min(ex, g.area.right), .bottom = y + g.line }, t.selection);
                u.textMid(c, f, .{ .left = row.left, .top = y, .right = sx, .bottom = row.bottom }, row.left, body[ls..le], ink);
                u.textMid(c, f, .{ .left = sx, .top = y, .right = @min(ex, row.right), .bottom = row.bottom }, row.left, body[ls..le], t.selection_text);
                u.textMid(c, f, .{ .left = ex, .top = y, .right = row.right, .bottom = row.bottom }, row.left, body[ls..le], ink);
            } else u.textMid(c, f, row, row.left, body[ls..le], ink);
            if (focused and !w.read_only and u.blink and lineOf(starts.items, w.caret) == li) {
                const cx = g.area.left + f.measure(body[ls..@min(w.caret, le)]);
                c.fill(.{ .left = cx, .top = y + s.px(1), .right = cx + s.line(1), .bottom = y + g.line - s.px(1) }, t.text);
            }
        }
        if (g.bar) |br| bar.draw(c, br, true, listBar(starts.items.len, g.shown, w.top), .none, .none, t, s);
    }

    // The text's byte nearest x, y
    fn textPosAt(u: *Ui, w: *const Widget, x: i32, y: i32) usize {
        const f = u.ui() orelse return 0;
        var starts: std.ArrayListUnmanaged(usize) = .empty;
        defer starts.deinit(a);
        const g = u.textGeo(w, f, &starts);
        const body = w.bodyText();
        const rel = @divFloor(y - g.area.top, g.line);
        const li = std.math.clamp(@as(isize, @intCast(w.top)) + rel, 0, @as(isize, @intCast(starts.items.len - 1)));
        const ls = starts.items[@intCast(li)];
        const le = lineEnd(body, starts.items, @intCast(li));
        var k = ls;
        var prev: i32 = 0;
        while (k < le) {
            const n = nextCp(body, k);
            const wd = f.measure(body[ls..n]);
            if (x - g.area.left < @divFloor(prev + wd, 2)) return k;
            prev = wd;
            k = n;
        }
        return le;
    }

    // The caret's line in view
    fn revealCaret(u: *Ui, w: *Widget) void {
        const f = u.ui() orelse return;
        var starts: std.ArrayListUnmanaged(usize) = .empty;
        defer starts.deinit(a);
        const g = u.textGeo(w, f, &starts);
        const li = lineOf(starts.items, w.caret);
        if (li < w.top) w.top = li;
        if (li >= w.top + g.shown) w.top = li + 1 - g.shown;
    }

    // Lines up (negative) or down from the caret, its x kept
    fn caretLines(u: *Ui, w: *Widget, by: isize) void {
        const f = u.ui() orelse return;
        var starts: std.ArrayListUnmanaged(usize) = .empty;
        defer starts.deinit(a);
        _ = u.textGeo(w, f, &starts);
        const body = w.bodyText();
        const li = lineOf(starts.items, w.caret);
        const ls = starts.items[li];
        const x = u.want_x orelse f.measure(body[ls..@min(w.caret, lineEnd(body, starts.items, li))]);
        u.want_x = x;
        const to: usize = @intCast(std.math.clamp(@as(isize, @intCast(li)) + by, 0, @as(isize, @intCast(starts.items.len - 1))));
        const ts = starts.items[to];
        const te = lineEnd(body, starts.items, to);
        var k = ts;
        var prev: i32 = 0;
        while (k < te) {
            const n = nextCp(body, k);
            const wd = f.measure(body[ts..n]);
            if (x < @divFloor(prev + wd, 2)) break;
            prev = wd;
            k = n;
        }
        w.caret = k;
    }

    fn scrollText(u: *Ui, w: *Widget, top: isize) void {
        const f = u.ui() orelse return;
        var starts: std.ArrayListUnmanaged(usize) = .empty;
        defer starts.deinit(a);
        const g = u.textGeo(w, f, &starts);
        const room: isize = @intCast(starts.items.len -| g.shown);
        w.top = @intCast(std.math.clamp(top, 0, room));
    }

    // A list's or text's scroll bar, and what it scrolls; null none
    const Scroll = struct { r: Rect, b: bar.Bar };

    fn scrollOf(u: *Ui, w: *const Widget) ?Scroll {
        switch (w.kind) {
            .dropdown => {
                if (!w.open or w.items.len <= drop_rows) return null;
                var r = u.dropRect(w).inset(u.s.line(1));
                r.left = r.right - bar.thickness(u.s);
                return .{ .r = r, .b = listBar(w.items.len, drop_rows, w.top) };
            },
            .list => {
                const n = w.rows();
                const g = u.listGeo(w, n);
                const br = g.bar orelse return null;
                return .{ .r = br, .b = listBar(n, g.shown, w.top) };
            },
            .text => {
                const f = u.ui() orelse return null;
                var starts: std.ArrayListUnmanaged(usize) = .empty;
                defer starts.deinit(a);
                const g = u.textGeo(w, f, &starts);
                const br = g.bar orelse return null;
                return .{ .r = br, .b = listBar(starts.items.len, g.shown, w.top) };
            },
            else => return null,
        }
    }

    fn scrollBy(u: *Ui, w: *Widget, to: isize) void {
        if (w.kind == .list) u.scrollList(w, to) else if (w.kind == .text) u.scrollText(w, to) else {
            const room: isize = @intCast(w.items.len -| drop_rows);
            w.top = @intCast(std.math.clamp(to, 0, room));
        }
    }

    // A slider's room for the thumb's middle
    fn sliderTrack(u: *Ui, w: *const Widget) Rect {
        const half = @divFloor(u.s.px(Theme.check_size), 2);
        return .{ .left = w.rect.left + half, .top = w.rect.top, .right = w.rect.right - half, .bottom = w.rect.bottom };
    }

    fn sliderX(u: *Ui, w: *const Widget) i32 {
        const r = u.sliderTrack(w);
        const span = @max(1, w.max - w.min);
        const p = std.math.clamp(w.pos, w.min, w.max) - w.min;
        return r.left + @as(i32, @intCast(@divFloor(@as(i64, p) * r.width(), span)));
    }

    // The slider's pos at x, by its step; true if it moved
    fn slideTo(u: *Ui, w: *Widget, x: i32) bool {
        const r = u.sliderTrack(w);
        const span = @max(1, w.max - w.min);
        const rel = std.math.clamp(x - r.left, 0, @max(1, r.width()));
        var p = w.min + @as(i32, @intCast(@divFloor(@as(i64, rel) * span + @divFloor(r.width(), 2), @max(1, r.width()))));
        const st = @max(1, w.step);
        p = w.min + @divFloor(p - w.min + @divFloor(st, 2), st) * st;
        p = std.math.clamp(p, w.min, w.max);
        if (p == w.pos) return false;
        w.pos = p;
        return true;
    }

    const bullet = "\u{2022}";

    fn shownTo(_: *Ui, w: *const Widget, from: usize, end: usize, buf: []u8) []const u8 {
        if (!w.password) return w.text[from..end];
        const n = @min(std.unicode.utf8CountCodepoints(w.text[from..end]) catch end, buf.len / bullet.len);
        for (0..n) |i| @memcpy(buf[i * bullet.len ..][0..bullet.len], bullet);
        return buf[0 .. n * bullet.len];
    }

    // THE EDIT MENU of a field, a spin or a text, as Windows' edit
    // controls: Undo, Cut, Copy, Paste, Delete, Select All, each
    // enabled when it can act. A choice comes back as its keys
    // (Ctrl+Z ...), queued in the client, so the program's own
    // handling of keys follows. A program passes the menu's events
    // (menuOwns, menuEvent)

    fn menuFor(u: *Ui, i: usize) bool {
        const w = u.get(i);
        if (u.window == null or u.clipboard == null) return false;
        return w.kind == .field or w.kind == .spin or w.kind == .text;
    }

    // At x, y in the window; false: none (no window given)
    pub fn editMenu(u: *Ui, i: usize, x: i32, y: i32) bool {
        if (!u.menuFor(i)) return false;
        const win = u.window.?;
        const c = u.clipboard.?;
        const f = u.ui() orelse return false;
        const info = c.info() catch return false;
        const w = u.get(i);
        u.focus = i;
        const ro = w.kind == .text and w.read_only;
        const sel = w.lo() != w.hi();
        const hidden = w.password;
        var cb: [16]u8 = undefined;
        const clip = (c.getClipboard(&cb) catch 0) > 0;
        const can_undo = if (w.history) |h| h.canUndo() else false;
        const list = [_]popup.Item{
            .{ .label = "Undo\tCtrl+Z", .id = EditCmd.undo, .enabled = can_undo and !ro },
            .{ .separator = true },
            .{ .label = "Cut\tCtrl+X", .id = EditCmd.cut, .enabled = sel and !ro and !hidden },
            .{ .label = "Copy\tCtrl+C", .id = EditCmd.copy, .enabled = sel and !hidden },
            .{ .label = "Paste\tCtrl+V", .id = EditCmd.paste, .enabled = clip and !ro },
            .{ .label = "Delete\tDel", .id = EditCmd.delete, .enabled = sel and !ro },
            .{ .separator = true },
            .{ .label = "Select All\tCtrl+A", .id = EditCmd.all, .enabled = w.raw().len > 0 },
        };
        edit_to = .{ .client = c, .window = win.id };
        edit_menu.open(.{
            .client = c,
            .theme = u.t,
            .scale = u.s,
            .font = f,
            .bold = u.font(Theme.text_size, 600),
            .screen_w = info.width,
            .screen_h = info.height,
        }, &list, win.x + x, win.y + y, editCommand);
        return true;
    }

    fn at(u: *Ui, x: i32, y: i32) ?usize {
        for (u.widgets.items, 0..) |w, i| {
            if (w.visible and w.enabled and w.kind != .label and w.kind != .progress and w.rect.contains(x, y)) return i;
        }
        return null;
    }

    // Over typed text (fields, a spin's number, IP addresses, dates,
    // texts): the I-beam, as Windows' edit controls; else the arrow.
    // Asked of ZWIN on a change only: a program's other windows
    // (EXPLORER's desktop) set their own
    fn pointerOver(u: *Ui, hit: ?usize, x: i32, y: i32) void {
        const want = if (hit) |i| switch (u.get(i).kind) {
            .field, .ipv4, .text, .date, .time => true,
            .spin => !spinArrows(u.get(i).rect, u.s).contains(x, y),
            else => false,
        } else false;
        if (want == u.beam) return;
        u.beam = want;
        if (u.clipboard) |c| c.setPointer(if (want) .text else .arrow) catch {};
    }

    fn focusable(u: *Ui, i: usize) bool {
        const w = u.widgets.items[i];
        return w.visible and w.enabled and w.kind != .label and w.kind != .progress;
    }

    pub fn setFocus(u: *Ui, i: ?usize) void {
        // a spin left: its number as it is (typed out of range: back)
        if (u.focus) |old| if (old != i and old < u.widgets.items.len and u.get(old).kind == .spin) u.get(old).setNumber(u.get(old).pos);
        u.focus = i;
        u.blink = true;
    }

    // Tab among the widgets for a window with parts of its own
    // (Files' lists): false past either end, the focus kept;
    // from none, the first (back: the last)
    pub fn tabWithin(u: *Ui, back: bool) bool {
        const old = u.focus;
        u.tab(back);
        const now = u.focus orelse return false;
        const o = old orelse return true;
        if ((back and now >= o) or (!back and now <= o)) {
            u.setFocus(old);
            return false;
        }
        return true;
    }

    fn tab(u: *Ui, back: bool) void {
        const n = u.widgets.items.len;
        if (n == 0) return;
        var i: usize = u.focus orelse (if (back) 0 else n - 1);
        for (0..n) |_| {
            i = if (back) (if (i == 0) n - 1 else i - 1) else (i + 1) % n;
            if (!u.focusable(i)) continue;
            // a radio group is entered at its checked one, once:
            const w = u.get(i);
            if (w.kind == .radio and !w.checked and u.groupChecked(w.group)) continue;
            if (w.kind == .radio and u.focus != null and u.get(u.focus.?).kind == .radio and u.get(u.focus.?).group == w.group) continue;
            break;
        }
        u.setFocus(i);
        u.cues = true;
        const w = u.get(i);
        if (w.kind == .field or w.kind == .spin) w.selectAll();
        if (w.kind == .ipv4) {
            w.caret = 0;
            w.anchor = 1;
        }
    }

    // The byte of field w nearest x
    fn posAt(u: *Ui, w: *const Widget, x: i32) usize {
        const f = u.ui() orelse return w.len;
        var buf: [1024]u8 = undefined;
        const inner = w.rect.inset(u.s.px(2));
        const caret_x = f.measure(u.shownTo(w, 0, w.caret, &buf));
        const scroll = @max(0, caret_x - (inner.width() - u.s.px(12)));
        const x0 = inner.left + u.s.px(6) - scroll;
        var k: usize = 0;
        var prev: i32 = 0;
        while (k < w.len) {
            const n = nextCp(w.value(), k);
            const wd = f.measure(u.shownTo(w, 0, n, &buf));
            if (x - x0 < @divFloor(prev + wd, 2)) return k;
            prev = wd;
            k = n;
        }
        return w.len;
    }

    fn groupChecked(u: *Ui, g: u8) bool {
        for (u.widgets.items) |w| {
            if (w.kind == .radio and w.group == g and w.checked and w.visible) return true;
        }
        return false;
    }

    // Checks a radio and unchecks the others of its group
    fn checkRadio(u: *Ui, i: usize) void {
        const g = u.get(i).group;
        for (u.widgets.items, 0..) |*w, k| {
            if (w.kind == .radio and w.group == g) w.checked = k == i;
        }
    }

    // activate: a list's row opened (double click, Enter); header: a
    // list's column header clicked (its sort and descending set)
    pub const Result = union(enum) { none, redraw, pressed: usize, enter, escape, changed: usize, activate: usize, header: usize };

    // An event for the widgets: what came of it
    pub fn event(u: *Ui, e: zwin.Event) Result {
        const K = zwin.EventKind;
        u.hover_area = null;
        switch (e.kind) {
            K.mouse_move => {
                if (u.sliding) |i| {
                    return if (u.slideTo(u.get(i), e.x)) .{ .changed = i } else .none;
                }
                if (u.thumb) |th| {
                    const w = u.get(th.i);
                    const sc = u.scrollOf(w) orelse return .none;
                    const gg = bar.geo(sc.r, true, sc.b, u.s);
                    u.scrollBy(w, bar.posAt(sc.r, true, sc.b, u.s, e.y - th.grab - gg.track.top));
                    return .redraw;
                }
                if (u.dragging) |i| {
                    const w = u.get(i);
                    const p = if (w.kind == .text) u.textPosAt(w, e.x, e.y) else u.posAt(w, e.x);
                    if (p == w.caret) return .none;
                    w.caret = p;
                    if (w.kind == .text) u.revealCaret(w);
                    return .redraw;
                }
                if (u.opened()) |i| {
                    const w = u.get(i);
                    if (w.kind == .date) {
                        const day: ?usize = switch (u.calHit(w, e.x, e.y)) {
                            .day => |d| d,
                            else => null,
                        };
                        if (day == w.hot_row) return .none;
                        w.hot_row = day;
                        return .redraw;
                    }
                    const k = u.dropRowAt(w, e.x, e.y);
                    if (k == null or k == w.hot_row) return .none;
                    w.hot_row = k;
                    return .redraw;
                }
                var changed = false;
                var whole = false; // more than hovered widgets changed
                var area: Rect = .{};
                const hit = u.at(e.x, e.y);
                u.pointerOver(hit, e.x, e.y);
                // a tooltip goes with the pointer, the next one later:
                if (hit != u.hover) {
                    u.hover = hit;
                    u.hover_at = zdos.millis();
                    if (u.tip_on) {
                        changed = true;
                        whole = true;
                    }
                    u.tip_on = false;
                }
                for (u.widgets.items, 0..) |*w, i| {
                    const hot = hit == i;
                    if (w.hot != hot) {
                        w.hot = hot;
                        changed = true;
                        area = area.hull(w.rect);
                    }
                    if (w.kind == .list or w.kind == .tabs) {
                        const row = if (!hot) null else if (w.kind == .list) u.rowAt(w, e.x, e.y) else u.tabAt(w, e.x, e.y);
                        const on_box = w.kind == .list and row != null and u.onCheck(w, row.?, e.x, e.y);
                        if (row != w.hot_row or on_box != w.hot_check) {
                            w.hot_row = row;
                            w.hot_check = on_box;
                            changed = true;
                            area = area.hull(w.rect);
                        }
                    }
                    if (u.capture == i and w.kind == .button and w.pressed != hot) {
                        w.pressed = hot;
                        changed = true;
                        area = area.hull(w.rect);
                    }
                }
                if (changed and !whole and !area.isEmpty()) u.hover_area = area;
                return if (changed) .redraw else .none;
            },
            K.mouse_leave => {
                u.pointerOver(null, 0, 0);
                for (u.widgets.items) |*w| {
                    w.hot = false;
                    if (!w.open) w.hot_row = null;
                }
                u.hover = null;
                u.tip_on = false;
                return .redraw;
            },
            K.wheel => {
                const d: isize = @as(i32, @bitCast(e.a));
                if (u.opened()) |i| {
                    const w = u.get(i);
                    // a calendar's: the months
                    if (w.kind == .date) {
                        if (!u.calRect(w).contains(e.x, e.y)) return .none;
                        calMonth(w, if (d > 0) -1 else 1);
                        return .{ .changed = i };
                    }
                    if (u.dropRect(w).contains(e.x, e.y)) {
                        u.scrollBy(w, @as(isize, @intCast(w.top)) - d);
                        return .redraw;
                    }
                }
                for (u.widgets.items, 0..) |*w, i| {
                    if (w.kind == .spin and w.visible and w.enabled and w.rect.contains(e.x, e.y)) {
                        return if (w.spinBy(@intCast(std.math.clamp(d, -10, 10)))) .{ .changed = i } else .none;
                    }
                    if (!w.visible or (w.kind != .list and w.kind != .text) or !w.rect.contains(e.x, e.y)) continue;
                    u.scrollBy(w, @as(isize, @intCast(w.top)) - 3 * d);
                    return .redraw;
                }
                return .none;
            },
            K.button_down => {
                // the right button on typed text: focused, its menu
                // at the release:
                if (e.a == 2) {
                    const i = u.at(e.x, e.y) orelse return .none;
                    if (!u.menuFor(i)) return .none;
                    u.focus = i;
                    u.cues = false;
                    return .redraw;
                }
                if (e.a != 1) return .none;
                u.cues = false;
                u.mods = e.b;
                u.tip_on = false;
                // an open dropdown takes the click: a row chosen, else closed
                if (u.opened()) |i| {
                    const w = u.get(i);
                    if (w.kind == .date) {
                        switch (u.calHit(w, e.x, e.y)) {
                            .prev, .next => |_| {
                                calMonth(w, if (u.calHit(w, e.x, e.y) == .prev) -1 else 1);
                                return .{ .changed = i };
                            },
                            .day => |d| {
                                w.open = false;
                                w.stamp[2] = d;
                                return .{ .changed = i };
                            },
                            .none => {
                                // on the field's button: closed as opened
                                if (!u.calRect(w).contains(e.x, e.y)) w.open = false;
                                return .redraw;
                            },
                        }
                    }
                    if (u.dropRowAt(w, e.x, e.y)) |k| {
                        w.open = false;
                        if (w.sel == k) return .redraw;
                        w.sel = k;
                        return .{ .changed = i };
                    }
                    const dr = u.dropRect(w);
                    if (dr.contains(e.x, e.y)) {
                        if (u.scrollOf(w)) |sc| return u.barClick(i, sc, e.x, e.y);
                        return .redraw;
                    }
                    w.open = false;
                    return .redraw;
                }
                const i = u.at(e.x, e.y) orelse return .redraw;
                const was_focused = u.focus == i;
                u.setFocus(i);
                const w = u.get(i);
                const now = zdos.millis();
                const double = u.last_click.i == i and now - u.last_click.at < 500;
                const prev_row = u.last_click.row;
                u.last_click = .{ .i = i, .at = now };
                switch (w.kind) {
                    .button => {
                        w.pressed = true;
                        u.capture = i;
                    },
                    .field, .spin => {
                        if (w.kind == .spin and spinArrows(w.rect, u.s).contains(e.x, e.y)) {
                            const up = e.y < w.rect.top + @divFloor(w.rect.height(), 2);
                            return if (w.spinBy(if (up) 1 else -1)) .{ .changed = i } else .redraw;
                        }
                        if (!was_focused) {
                            // into a field: all of it
                            w.selectAll();
                        } else if (double) {
                            const p = u.posAt(w, e.x);
                            const t = w.value();
                            var lo = p;
                            while (lo > 0 and wordChar(t[lo - 1])) lo -= 1;
                            var hi = p;
                            while (hi < t.len and wordChar(t[hi])) hi += 1;
                            w.anchor = lo;
                            w.caret = hi;
                        } else {
                            w.caret = u.posAt(w, e.x);
                            if (!shiftHeld(e.b)) w.anchor = w.caret;
                            u.dragging = i;
                        }
                    },
                    .check => {
                        w.checked = !w.checked;
                        return .{ .pressed = i };
                    },
                    .radio => {
                        u.checkRadio(i);
                        return .{ .pressed = i };
                    },
                    .ipv4 => {
                        const q = @max(1, @divFloor(w.rect.width(), 4));
                        w.caret = @intCast(std.math.clamp(@divFloor(e.x - w.rect.left, q), 0, 3));
                        w.anchor = 1;
                    },
                    .slider => {
                        u.sliding = i;
                        if (u.slideTo(w, e.x)) return .{ .changed = i };
                    },
                    .list => {
                        if (u.scrollOf(w)) |sc| if (sc.r.contains(e.x, e.y)) return u.barClick(i, sc, e.x, e.y);
                        if (u.headerAt(w, e.x, e.y)) |k| {
                            if (w.sort == k) w.descending = !w.descending else {
                                w.sort = k;
                                w.descending = false;
                            }
                            return .{ .header = i };
                        }
                        const r = u.rowAt(w, e.x, e.y) orelse return .redraw;
                        // its check box: flipped, no double click
                        if (u.onCheck(w, r, e.x, e.y)) {
                            u.last_click = .{};
                            return u.toggleRow(i, r);
                        }
                        u.last_click.row = r;
                        if (double and prev_row == r) {
                            u.last_click = .{};
                            w.sel = r;
                            return .{ .activate = i };
                        }
                        return u.selectRow(i, r);
                    },
                    .text => {
                        if (u.scrollOf(w)) |sc| if (sc.r.contains(e.x, e.y)) return u.barClick(i, sc, e.x, e.y);
                        const p = u.textPosAt(w, e.x, e.y);
                        u.want_x = null;
                        if (double) {
                            const t = w.bodyText();
                            var lo = p;
                            while (lo > 0 and wordChar(t[lo - 1])) lo -= 1;
                            var hi = p;
                            while (hi < t.len and wordChar(t[hi])) hi += 1;
                            w.anchor = lo;
                            w.caret = hi;
                        } else {
                            w.caret = p;
                            if (!shiftHeld(e.b)) w.anchor = p;
                            u.dragging = i;
                        }
                    },
                    .dropdown => u.openDrop(w, !w.open),
                    .date, .time => {
                        if (u.stampButton(w).contains(e.x, e.y)) {
                            if (w.kind == .date) return u.openCalendar(w);
                            // the spin: its upper half up
                            const up = e.y < w.rect.top + @divFloor(w.rect.height(), 2);
                            stampStep(w, @min(w.caret, 2), if (up) 1 else -1);
                            return .{ .changed = i };
                        }
                        fixStamp(&w.stamp);
                        w.caret = u.stampPartAt(w, e.x);
                        w.anchor = 0;
                    },
                    .tabs => {
                        const k = u.tabAt(w, e.x, e.y) orelse return .redraw;
                        if (w.sel == k) return .redraw;
                        w.sel = k;
                        return .{ .changed = i };
                    },
                    .label, .progress => {},
                }
                return .redraw;
            },
            K.button_up => {
                if (e.a == 2) {
                    const i = u.at(e.x, e.y) orelse return .none;
                    return if (u.editMenu(i, e.x, e.y)) .redraw else .none;
                }
                u.dragging = null;
                if (u.thumb != null) {
                    u.thumb = null;
                    return .redraw;
                }
                if (u.sliding) |_| {
                    u.sliding = null;
                    return .redraw;
                }
                const i = u.capture orelse return .none;
                u.capture = null;
                const w = u.get(i);
                const was = w.pressed;
                w.pressed = false;
                return if (was) .{ .pressed = i } else .redraw;
            },
            K.key_down => {
                // the menu key, Shift+F10: the focused text's menu
                const shifted = e.b & (zdos.Mod.left_shift | zdos.Mod.right_shift) != 0;
                if (e.a == 0xE05D or (e.a == 0x44 and shifted)) if (u.focus) |i| {
                    const r = u.get(i).rect;
                    if (u.editMenu(i, r.left + u.s.px(8), r.bottom)) return .redraw;
                };
                const r = u.key(e.a, e.b);
                // a spin's text edited: its number from it
                if (r == .changed and u.get(r.changed).kind == .spin) u.get(r.changed).spinTyped();
                return r;
            },
            K.char => {
                const i = u.focus orelse return .none;
                const w = u.get(i);
                if (w.kind == .ipv4) return u.ipChar(i, e.a);
                if (w.kind == .date or w.kind == .time) return u.stampChar(i, e.a);
                if (w.kind == .list) return u.typeAhead(i, e.a);
                if (w.kind == .text) {
                    if (w.read_only or e.a < 0x20 or e.a == 0x7F) return .none;
                    var tb: [4]u8 = undefined;
                    const tn = std.unicode.utf8Encode(@intCast(e.a), &tb) catch return .none;
                    w.bodyInsert(tb[0..tn]);
                    u.want_x = null;
                    u.revealCaret(w);
                    u.blink = true;
                    return .{ .changed = i };
                }
                if (w.kind == .spin) {
                    if (!(e.a >= '0' and e.a <= '9') and !(e.a == '-' and w.min < 0)) return .none;
                    w.insert(&.{@intCast(e.a)});
                    w.spinTyped();
                    u.blink = true;
                    return .{ .changed = i };
                }
                if (w.kind != .field or e.a < 0x20 or e.a == 0x7F) return .none;
                var b: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(@intCast(e.a), &b) catch return .none;
                w.insert(b[0..n]);
                u.blink = true;
                return .{ .changed = i };
            },
            else => return .none,
        }
    }

    // An IPv4 field's character: digits (0-255, on after three),
    // '.' or ' ' to the next octet
    fn ipChar(u: *Ui, i: usize, cp: u32) Result {
        const w = u.get(i);
        var k = @min(w.caret, 3);
        u.blink = true;
        if (cp == '.' or cp == ' ') {
            if (w.octet(k).len == 0 or k == 3) return .none;
            w.caret = k + 1;
            w.anchor = 1;
            return .redraw;
        }
        if (cp < '0' or cp > '9') return .none;
        var cur: []const u8 = if (w.anchor == 1) "" else w.octet(k);
        if (cur.len == 3) {
            if (k == 3) return .none;
            k += 1;
            cur = "";
        }
        var b: [3]u8 = undefined;
        @memcpy(b[0..cur.len], cur);
        b[cur.len] = @intCast(cp);
        const v = b[0 .. cur.len + 1];
        if ((std.fmt.parseInt(u16, v, 10) catch 256) > 255) return .none;
        w.setOctet(k, v);
        w.caret = k;
        w.anchor = 0;
        if (v.len == 3 and k < 3) {
            w.caret = k + 1;
            w.anchor = 1;
        }
        return .{ .changed = i };
    }

    fn ipKey(u: *Ui, i: usize, code: u32, ctrl: bool) Result {
        const w = u.get(i);
        const k = @min(w.caret, 3);
        u.blink = true;
        if (ctrl) {
            switch (zdos.win32.virtualKey(@truncate(code))) {
                'A' => w.anchor = 1,
                'C' => if (u.clipboard) |c| c.setClipboard(w.value()) catch {},
                'V' => if (u.clipboard) |c| {
                    var buf: [64]u8 = undefined;
                    const n = c.getClipboard(&buf) catch 0;
                    const pasted = buf[0..@min(n, buf.len)];
                    w.setAddress(pasted[0 .. std.mem.indexOfAny(u8, pasted, "\r\n") orelse pasted.len]);
                    return .{ .changed = i };
                },
                else => return .none,
            }
            return .redraw;
        }
        switch (code) {
            0x0E => { // backspace, into the octet before when empty
                const o = w.octet(k);
                if (w.anchor == 1 and o.len > 0) {
                    w.setOctet(k, "");
                } else if (o.len > 0) {
                    w.setOctet(k, o[0 .. o.len - 1]);
                } else if (k > 0) {
                    w.caret = k - 1;
                    const p = w.octet(k - 1);
                    if (p.len > 0) w.setOctet(k - 1, p[0 .. p.len - 1]);
                } else return .none;
                w.anchor = 0;
                return .{ .changed = i };
            },
            0xE053 => {
                w.setOctet(k, "");
                w.anchor = 0;
                return .{ .changed = i };
            },
            0xE04B => w.caret = if (k > 0) k - 1 else 0,
            0xE04D => w.caret = @min(k + 1, 3),
            0xE047 => w.caret = 0,
            0xE04F => w.caret = 3,
            else => return .none,
        }
        w.anchor = 1;
        return .redraw;
    }

    fn barClick(u: *Ui, i: usize, sc: Scroll, x: i32, y: i32) Result {
        const w = u.get(i);
        const top: isize = @intCast(w.top);
        const page: isize = @intCast(@max(1, sc.b.page));
        switch (bar.hit(sc.r, true, sc.b, u.s, x, y)) {
            .up => u.scrollBy(w, top - 1),
            .down => u.scrollBy(w, top + 1),
            .page_up => u.scrollBy(w, top - page),
            .page_down => u.scrollBy(w, top + page),
            .thumb => u.thumb = .{ .i = i, .grab = y - bar.geo(sc.r, true, sc.b, u.s).thumb.top },
            .none => {},
        }
        return .redraw;
    }

    // The caret's line: its start and end
    fn caretLine(u: *Ui, w: *const Widget) [2]usize {
        const f = u.ui() orelse return .{ 0, w.body.items.len };
        var starts: std.ArrayListUnmanaged(usize) = .empty;
        defer starts.deinit(a);
        _ = u.textGeo(w, f, &starts);
        const li = lineOf(starts.items, w.caret);
        return .{ starts.items[li], lineEnd(w.bodyText(), starts.items, li) };
    }

    fn textShown(u: *Ui, w: *const Widget) usize {
        const f = u.ui() orelse return 1;
        var starts: std.ArrayListUnmanaged(usize) = .empty;
        defer starts.deinit(a);
        return u.textGeo(w, f, &starts).shown;
    }

    // A multi-line text's keys (read-only: moving, selecting, copying)
    fn textKey(u: *Ui, i: usize, code: u32, shift: bool, ctrl: bool) Result {
        const w = u.get(i);
        const t = w.bodyText();
        u.blink = true;
        if (ctrl) switch (zdos.win32.virtualKey(@truncate(code))) {
            'A' => {
                w.anchor = 0;
                w.caret = t.len;
                return .redraw;
            },
            // undo, redo (Ctrl+Shift+Z too):
            'Z', 'Y' => {
                if (w.read_only) return .none;
                const back = zdos.win32.virtualKey(@truncate(code)) == 'Z' and !shift;
                if (!w.undoStep(back)) return .none;
                u.want_x = null;
                u.revealCaret(w);
                return .{ .changed = i };
            },
            'C' => {
                if (u.clipboard) |c| c.setClipboard(t[w.lo()..w.hi()]) catch {};
                return .none;
            },
            'X' => {
                if (w.read_only) return .none;
                if (u.clipboard) |c| c.setClipboard(t[w.lo()..w.hi()]) catch {};
                if (!w.bodyDeleteSel()) return .none;
                u.revealCaret(w);
                return .{ .changed = i };
            },
            'V' => {
                if (w.read_only) return .none;
                const c = u.clipboard orelse return .none;
                var buf: [4096]u8 = undefined;
                const n = c.getClipboard(&buf) catch 0;
                // its lines' \r dropped:
                var clean: [4096]u8 = undefined;
                var m: usize = 0;
                for (buf[0..@min(n, buf.len)]) |ch| {
                    if (ch == '\r') continue;
                    clean[m] = ch;
                    m += 1;
                }
                w.bodyInsert(clean[0..m]);
                u.want_x = null;
                u.revealCaret(w);
                return .{ .changed = i };
            },
            else => {},
        };
        switch (code) {
            0x0E, 0xE053 => {
                if (w.read_only) return .none;
                if (!w.bodyDeleteSel()) {
                    if (code == 0x0E and w.caret > 0) {
                        w.anchor = prevCp(t, w.caret);
                    } else if (code == 0xE053 and w.caret < t.len) {
                        w.anchor = nextCp(t, w.caret);
                    } else return .none;
                    _ = w.bodyDeleteSel();
                }
                u.want_x = null;
                u.revealCaret(w);
                return .{ .changed = i };
            },
            0xE04B => {
                w.caret = if (!shift and w.lo() != w.hi()) w.lo() else prevCp(t, w.caret);
                u.want_x = null;
            },
            0xE04D => {
                w.caret = if (!shift and w.lo() != w.hi()) w.hi() else nextCp(t, w.caret);
                u.want_x = null;
            },
            0xE048 => u.caretLines(w, -1),
            0xE050 => u.caretLines(w, 1),
            0xE049, 0xE051 => {
                const page: isize = @intCast(@max(1, u.textShown(w) -| 1));
                u.caretLines(w, if (code == 0xE049) -page else page);
            },
            0xE047 => {
                w.caret = if (ctrl) 0 else u.caretLine(w)[0];
                u.want_x = null;
            },
            0xE04F => {
                w.caret = if (ctrl) t.len else u.caretLine(w)[1];
                u.want_x = null;
            },
            else => return .none,
        }
        if (!shift) w.anchor = w.caret;
        u.revealCaret(w);
        return .redraw;
    }

    fn shiftHeld(mods: u32) bool {
        return mods & (zdos.Mod.left_shift | zdos.Mod.right_shift) != 0;
    }

    fn key(u: *Ui, code: u32, mods: u32) Result {
        const M = zdos.Mod;
        const shift = shiftHeld(mods);
        const ctrl = mods & (M.left_ctrl | M.right_ctrl) != 0;
        const alt = mods & (M.left_alt | M.right_alt) != 0;
        u.mods = mods;
        u.tip_on = false;
        // an open dropdown's list takes the keys:
        if (u.opened()) |i| {
            const w = u.get(i);
            // a calendar's: days, weeks (Up, Down), months (Page Up, Down)
            if (w.kind == .date) {
                switch (code) {
                    0xE04B, 0xE04D, 0xE048, 0xE050 => {
                        const d: i32 = switch (code) {
                            0xE04B => -1,
                            0xE04D => 1,
                            0xE048 => -7,
                            else => 7,
                        };
                        var day: i32 = @as(i32, w.stamp[2]) + d;
                        if (day < 1) {
                            calMonth(w, -1);
                            day += daysIn(w.stamp[0], w.stamp[1]);
                        } else if (day > daysIn(w.stamp[0], w.stamp[1])) {
                            day -= daysIn(w.stamp[0], w.stamp[1]);
                            calMonth(w, 1);
                        }
                        w.stamp[2] = @intCast(day);
                        fixStamp(&w.stamp);
                        return .{ .changed = i };
                    },
                    0xE049, 0xE051 => {
                        calMonth(w, if (code == 0xE049) -1 else 1);
                        return .{ .changed = i };
                    },
                    0x1C, 0xE01C, 0x39, 0x01, 0x0F, 0x3E => {
                        w.open = false;
                        return .redraw;
                    },
                    else => return .none,
                }
            }
            switch (code) {
                0xE048, 0xE050 => {
                    const n = w.items.len;
                    if (n == 0) return .none;
                    const cur: isize = if (w.hot_row) |h| @intCast(h) else -1;
                    const to: usize = @intCast(std.math.clamp(cur + @as(isize, if (code == 0xE048) -1 else 1), 0, @as(isize, @intCast(n - 1))));
                    w.hot_row = to;
                    if (to < w.top) w.top = to;
                    if (to >= w.top + drop_rows) w.top = to + 1 - drop_rows;
                    return .redraw;
                },
                0x1C, 0xE01C, 0x39 => {
                    w.open = false;
                    if (w.hot_row) |h| if (w.sel != h) {
                        w.sel = h;
                        return .{ .changed = i };
                    };
                    return .redraw;
                },
                0x01, 0x0F, 0x3E => {
                    w.open = false;
                    return .redraw;
                },
                else => return .none,
            }
        }
        switch (code) {
            0x0F => {
                u.tab(shift);
                return .redraw;
            },
            0x1C, 0xE01C => {
                if (u.focus) |i| {
                    const fw = u.get(i);
                    if (fw.kind == .button) return .{ .pressed = i };
                    if (fw.kind == .list and fw.sel != null) return .{ .activate = i };
                    if (fw.kind == .text and !fw.read_only) {
                        fw.bodyInsert("\n");
                        u.want_x = null;
                        u.revealCaret(fw);
                        return .{ .changed = i };
                    }
                }
                for (u.widgets.items, 0..) |w, i| {
                    if (w.default and w.visible) return .{ .pressed = i };
                }
                return .enter;
            },
            0x01 => return .escape,
            else => {},
        }
        const i = u.focus orelse return .none;
        const w = u.get(i);
        if (code == 0x39 and w.kind == .button) return .{ .pressed = i };
        if (code == 0x39 and w.kind == .check) {
            w.checked = !w.checked;
            return .{ .pressed = i };
        }
        if (code == 0x39 and w.kind == .radio) {
            u.checkRadio(i);
            return .{ .pressed = i };
        }
        if (w.kind == .radio and (code == 0xE048 or code == 0xE050 or code == 0xE04B or code == 0xE04D)) {
            // arrows within the group
            const back = code == 0xE048 or code == 0xE04B;
            const n = u.widgets.items.len;
            var k = i;
            for (0..n) |_| {
                k = if (back) (if (k == 0) n - 1 else k - 1) else (k + 1) % n;
                const o = u.get(k);
                if (o.kind == .radio and o.group == w.group and o.visible) break;
            }
            u.setFocus(k);
            u.checkRadio(k);
            u.cues = true;
            return .{ .pressed = k };
        }
        if (w.kind == .ipv4) return u.ipKey(i, code, ctrl);
        if (w.kind == .date or w.kind == .time) return u.stampKey(i, code, alt);
        if (w.kind == .text) return u.textKey(i, code, shift, ctrl);
        if (w.kind == .list) {
            const n = w.rows();
            if (n == 0) return .none;
            if (code == 0x39) if (w.sel) |r| if (w.source) |src| if (src.toggle != null) return u.toggleRow(i, r);
            const g = u.listGeo(w, n);
            const cur: isize = if (w.sel) |x| @intCast(x) else -1;
            const page: isize = @intCast(@max(1, g.shown -| 1));
            const to: isize = switch (code) {
                0xE048 => cur - 1,
                0xE050 => cur + 1,
                0xE049 => cur - page,
                0xE051 => cur + page,
                0xE047 => 0,
                0xE04F => @intCast(n - 1),
                else => return .none,
            };
            return u.selectRow(i, @intCast(std.math.clamp(to, 0, @as(isize, @intCast(n - 1)))));
        }
        if (w.kind == .dropdown or w.kind == .tabs) {
            if (w.kind == .dropdown and (code == 0x39 or code == 0x3E or (alt and code == 0xE050))) {
                u.openDrop(w, true);
                return .redraw;
            }
            const n = w.items.len;
            if (n == 0) return .none;
            const cur: isize = if (w.sel) |x| @intCast(x) else -1;
            const to: isize = switch (code) {
                0xE04B => cur - 1,
                0xE04D => cur + 1,
                0xE048 => if (w.kind == .dropdown) cur - 1 else return .none,
                0xE050 => if (w.kind == .dropdown) cur + 1 else return .none,
                0xE047 => 0,
                0xE04F => @intCast(n - 1),
                else => return .none,
            };
            const k: usize = @intCast(std.math.clamp(to, 0, @as(isize, @intCast(n - 1))));
            if (w.sel == k) return .none;
            w.sel = k;
            return .{ .changed = i };
        }
        if (w.kind == .slider) {
            const st = @max(1, w.step);
            const page = @max(4, @divFloor(w.max - w.min, st * 10)) * st;
            const p = switch (code) {
                0xE04B, 0xE050 => w.pos - st, // left, down
                0xE04D, 0xE048 => w.pos + st,
                0xE049 => w.pos + page,
                0xE051 => w.pos - page,
                0xE047 => w.min,
                0xE04F => w.max,
                else => return .none,
            };
            const to = std.math.clamp(p, w.min, w.max);
            if (to == w.pos) return .none;
            w.pos = to;
            return .{ .changed = i };
        }
        if (w.kind == .spin) {
            const d: i32 = switch (code) {
                0xE048 => 1,
                0xE050 => -1,
                0xE049 => 10,
                0xE051 => -10,
                else => 0,
            };
            if (d != 0) return if (w.spinBy(d)) .{ .changed = i } else .none;
        }
        if (w.kind != .field and w.kind != .spin) return .none;
        const t = w.value();
        if (ctrl) {
            switch (zdos.win32.virtualKey(@truncate(code))) {
                'A' => w.selectAll(),
                // undo, redo (Ctrl+Shift+Z too):
                'Z' => return if (w.undoStep(!shift)) .{ .changed = i } else .none,
                'Y' => return if (w.undoStep(false)) .{ .changed = i } else .none,
                // never out of a password field:
                'C' => if (u.clipboard) |c| if (!w.password) c.setClipboard(t[w.lo()..w.hi()]) catch {},
                'X' => {
                    if (u.clipboard) |c| if (!w.password) c.setClipboard(t[w.lo()..w.hi()]) catch {};
                    if (w.deleteSel()) return .{ .changed = i };
                },
                'V' => if (u.clipboard) |c| {
                    var buf: [256]u8 = undefined;
                    const n = c.getClipboard(&buf) catch 0;
                    const pasted = buf[0..@min(n, buf.len)];
                    const line = pasted[0 .. std.mem.indexOfAny(u8, pasted, "\r\n") orelse pasted.len];
                    w.insert(line);
                    return .{ .changed = i };
                },
                else => return .none,
            }
            return .redraw;
        }
        switch (code) {
            0x0E => { // backspace
                if (!w.deleteSel() and w.caret > 0) {
                    w.anchor = prevCp(t, w.caret);
                    _ = w.deleteSel();
                }
                u.blink = true;
                return .{ .changed = i };
            },
            0xE053 => { // delete
                if (!w.deleteSel() and w.caret < w.len) {
                    w.anchor = nextCp(t, w.caret);
                    _ = w.deleteSel();
                }
                u.blink = true;
                return .{ .changed = i };
            },
            0xE04B => {
                if (!shift and w.lo() != w.hi()) w.caret = w.lo() else w.caret = prevCp(t, w.caret);
                if (!shift) w.anchor = w.caret;
            },
            0xE04D => {
                if (!shift and w.lo() != w.hi()) w.caret = w.hi() else w.caret = nextCp(t, w.caret);
                if (!shift) w.anchor = w.caret;
            },
            0xE047 => {
                w.caret = 0;
                if (!shift) w.anchor = 0;
            },
            0xE04F => {
                w.caret = w.len;
                if (!shift) w.anchor = w.len;
            },
            else => return .none,
        }
        u.blink = true;
        return .redraw;
    }
};

// WHAT A PROGRAM'S DIALOGS USE (filedialog, colordialog): its ZWIN
// client and fonts, the theme and scale, the screen; owner: the
// window they're modal to (0: none)
pub const Host = struct {
    client: *zwin.Client,
    fonts: *gdi.Fonts,
    theme: *const Theme = &gdi.dark,
    scale: gdi.Scale = .{},
    screen_w: i32,
    screen_h: i32,
    owner: u32 = 0,

    pub fn font(h: *const Host) ?*gdi.Font {
        return h.fonts.get(.{ .size = Theme.text_size, .weight = h.theme.text_weight }, h.scale.dpi) catch null;
    }

    pub fn newUi(h: *const Host) Ui {
        return .{ .fonts = h.fonts, .t = h.theme, .s = h.scale, .clipboard = h.client };
    }

    // A dialog's window, w x ht logical, in the screen's middle,
    // hidden until shown; modal to owner
    pub fn window(h: *const Host, title: []const u8, w: i32, ht: i32) ?zwin.Window {
        const s = h.scale;
        const win = h.client.create(title, @divFloor(h.screen_w - s.px(w), 2), @divFloor(h.screen_h - s.px(ht), 2), s.px(w), s.px(ht), zwin.Flag.fixed | zwin.Flag.no_minimize | zwin.Flag.no_maximize | zwin.Flag.hidden) catch return null;
        if (h.owner != 0 and h.owner != win.id) h.client.setOwner(&win, h.owner, true) catch {};
        return win;
    }

    // Its size again (a new scale): centred
    pub fn resize(h: *const Host, win: *zwin.Window, w: i32, ht: i32) void {
        const s = h.scale;
        if (win.surface.width == s.px(w) and win.surface.height == s.px(ht)) return;
        h.client.move(win, @divFloor(h.screen_w - s.px(w), 2), @divFloor(h.screen_h - s.px(ht), 2), s.px(w), s.px(ht)) catch {};
    }
};

// The boot drive's letter (COMSPEC's)
pub fn bootDrive() u8 {
    var buf: [300]u8 = undefined;
    const spec = zdos.getVar("COMSPEC", &buf) orelse return 'C';
    return if (spec.len > 1 and spec[1] == ':') std.ascii.toUpper(spec[0]) else 'C';
}

// The edit menu (Ui.editMenu): one at a time, for the program
const EditCmd = struct {
    const undo: u32 = 1;
    const cut: u32 = 2;
    const copy: u32 = 3;
    const paste: u32 = 4;
    const delete: u32 = 5;
    const all: u32 = 6;
};

var edit_menu: popup.Menu = .{};
var edit_to: struct { client: ?*zwin.Client = null, window: u32 = 0 } = .{};

pub fn menuOwns(id: u32) bool {
    return edit_menu.owns(id);
}

pub fn menuEvent(e: zwin.Event) void {
    edit_menu.event(e);
}

pub fn menuOpen() bool {
    return edit_menu.isOpen();
}

// A choice as its keys to the window the menu came from
fn editCommand(id: u32) void {
    const c = edit_to.client orelse return;
    const ctrl = zdos.Mod.left_ctrl;
    const k: [2]u32 = switch (id) {
        EditCmd.undo => .{ 0x2C, ctrl }, // Z
        EditCmd.cut => .{ 0x2D, ctrl }, // X
        EditCmd.copy => .{ 0x2E, ctrl }, // C
        EditCmd.paste => .{ 0x2F, ctrl }, // V
        EditCmd.delete => .{ 0xE053, 0 },
        EditCmd.all => .{ 0x1E, ctrl }, // A
        else => return,
    };
    const K = zwin.EventKind;
    _ = c.queueEvent(.{ .kind = K.key_down, .window = edit_to.window, .a = k[0], .b = k[1] });
    _ = c.queueEvent(.{ .kind = K.key_up, .window = edit_to.window, .a = k[0], .b = k[1] });
}
