// A TREE for ZDOS's programs: the program's nodes (Source), opened
// and closed by their arrows. The program passes its window's events
// to event and calls refresh after the nodes change.
const std = @import("std");
const zdos = @import("zdos.zig");
const gdi = @import("gdi/gdi.zig");
const zwin = @import("zwin.zig");
const uikit = @import("ui.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const sb = gdi.scrollbar;
const a = zdos.allocator;

pub const Source = struct {
    ctx: *anyopaque,
    // parent's index-th child (null: the top's), null past the last
    child: *const fn (ctx: *anyopaque, parent: ?u64, index: usize) ?u64,
    label: *const fn (ctx: *anyopaque, node: u64, buf: []u8) []const u8,
    has_children: *const fn (ctx: *anyopaque, node: u64) bool,
    icon: ?*const fn (ctx: *anyopaque, node: u64, open: bool) ?gdi.icons.Kind = null,
};

pub const Result = union(enum) { none, redraw, changed: u64, activate: u64, opened: u64, closed: u64 };

const Row = struct { node: u64, depth: u16, kids: bool, parent: ?usize };

const indent = 16; // logical, a level's
const max_depth = 64;

pub const Tree = struct {
    rect: Rect = .{},
    source: Source,
    flat: bool = false, // on a panel: no frame, no fill
    open: std.AutoHashMapUnmanaged(u64, void) = .empty,
    rows: std.ArrayListUnmanaged(Row) = .empty,
    top: usize = 0,
    sel: ?u64 = null,
    hot: ?usize = null,
    focused: bool = false,
    thumb: ?i32 = null, // the bar's thumb held: where taken
    last_click: struct { row: ?usize = null, at: u64 = 0 } = .{},

    pub fn deinit(tr: *Tree) void {
        tr.open.deinit(a);
        tr.rows.deinit(a);
    }

    pub fn isOpen(tr: *const Tree, node: u64) bool {
        return tr.open.contains(node);
    }

    // The rows again from Source (nodes added, removed, renamed)
    pub fn refresh(tr: *Tree) void {
        tr.rows.clearRetainingCapacity();
        tr.walk(null, 0, null);
        tr.hot = null;
        if (tr.sel) |n| if (tr.rowOf(n) == null) {
            tr.sel = null;
        };
        tr.top = @min(tr.top, tr.rows.items.len -| 1);
    }

    fn walk(tr: *Tree, parent: ?u64, depth: u16, parent_row: ?usize) void {
        if (depth >= max_depth) return;
        const src = tr.source;
        var i: usize = 0;
        while (src.child(src.ctx, parent, i)) |node| : (i += 1) {
            const kids = src.has_children(src.ctx, node);
            tr.rows.append(a, .{ .node = node, .depth = depth, .kids = kids, .parent = parent_row }) catch return;
            const here = tr.rows.items.len - 1;
            if (kids and tr.open.contains(node)) tr.walk(node, depth + 1, here);
        }
    }

    fn rowOf(tr: *const Tree, node: u64) ?usize {
        for (tr.rows.items, 0..) |r, i| {
            if (r.node == node) return i;
        }
        return null;
    }

    pub fn setOpen(tr: *Tree, node: u64, on: bool) void {
        if (on) tr.open.put(a, node, {}) catch {} else _ = tr.open.remove(node);
        tr.refresh();
    }

    // A node selected and in sight (its parents open: the program's)
    pub fn select(tr: *Tree, u: *uikit.Ui, node: ?u64) void {
        tr.sel = node;
        if (node) |n| if (tr.rowOf(n)) |r| tr.reveal(u, r);
    }

    // GEOMETRY

    fn inner(tr: *const Tree, u: *uikit.Ui) Rect {
        return if (tr.flat) tr.rect else tr.rect.inset(u.s.line(1));
    }

    fn shown(tr: *const Tree, u: *uikit.Ui) usize {
        return @intCast(@max(1, @divFloor(tr.inner(u).height(), u.s.px(Theme.row_height))));
    }

    fn barRect(tr: *const Tree, u: *uikit.Ui) ?Rect {
        if (tr.rows.items.len <= tr.shown(u)) return null;
        const r = tr.inner(u);
        return .{ .left = r.right - sb.thickness(u.s), .top = r.top, .right = r.right, .bottom = r.bottom };
    }

    fn barOf(tr: *const Tree, u: *uikit.Ui) sb.Bar {
        return .{ .min = 0, .max = @max(0, @as(i32, @intCast(tr.rows.items.len)) - 1), .page = @intCast(tr.shown(u)), .pos = @intCast(tr.top) };
    }

    fn rowsRect(tr: *const Tree, u: *uikit.Ui) Rect {
        var r = tr.inner(u);
        if (tr.barRect(u)) |b| r.right = b.left;
        return r;
    }

    fn rowAt(tr: *const Tree, u: *uikit.Ui, x: i32, y: i32) ?usize {
        const r = tr.rowsRect(u);
        if (!r.contains(x, y)) return null;
        const k = tr.top + @as(usize, @intCast(@divFloor(y - r.top, u.s.px(Theme.row_height))));
        return if (k < tr.rows.items.len) k else null;
    }

    // Row k's arrow (the click that opens and closes)
    fn arrowRect(tr: *const Tree, u: *uikit.Ui, k: usize) Rect {
        const s = u.s;
        const r = tr.rowsRect(u);
        const rh = s.px(Theme.row_height);
        const x = r.left + s.px(4) + @as(i32, tr.rows.items[k].depth) * s.px(indent);
        const y = r.top + @as(i32, @intCast(k - tr.top)) * rh;
        return Rect.xywh(x, y, s.px(16), rh);
    }

    fn scrollTo(tr: *Tree, u: *uikit.Ui, top: isize) void {
        const most = tr.rows.items.len -| tr.shown(u);
        tr.top = @intCast(std.math.clamp(top, 0, @as(isize, @intCast(most))));
    }

    fn reveal(tr: *Tree, u: *uikit.Ui, k: usize) void {
        const n = tr.shown(u);
        if (k < tr.top) tr.top = k;
        if (k >= tr.top + n) tr.top = k + 1 - n;
    }

    // DRAWING

    pub fn draw(tr: *const Tree, c: *gdi.Canvas, u: *uikit.Ui) void {
        const t = u.t;
        const s = u.s;
        const f = u.ui() orelse return;
        const back = if (tr.flat) t.background else t.list;
        const rad: f32 = @floatFromInt(s.px(Theme.radius));
        if (!tr.flat) {
            c.fill(tr.rect, back);
            c.frame(tr.rect, s.line(1), if (tr.focused and u.cues) t.focus else t.border);
        }
        const rr = tr.rowsRect(u);
        const rh = s.px(Theme.row_height);
        const src = tr.source;
        var buf: [512]u8 = undefined;
        var k = tr.top;
        while (k < tr.rows.items.len and k < tr.top + tr.shown(u) + 1) : (k += 1) {
            const row_data = tr.rows.items[k];
            const y = rr.top + @as(i32, @intCast(k - tr.top)) * rh;
            const row = Rect{ .left = rr.left, .top = y, .right = rr.right, .bottom = @min(y + rh, rr.bottom) };
            if (row.isEmpty()) break;
            const selected = tr.sel == row_data.node;
            if (tr.flat) {
                if (selected) c.fillRound(row, rad, t.selection) else if (tr.hot == k) c.fillRound(row, rad, uikit.flatHover(t));
            } else if (selected) {
                c.fill(row, if (tr.focused) t.selection else gdi.mix(back, t.text, 40));
            } else if (tr.hot == k) c.fill(row, gdi.mix(back, t.text, 18));
            const ink = if (selected and (tr.focused or tr.flat)) t.selection_text else t.text;
            const ar = tr.arrowRect(u, k);
            const open = tr.open.contains(row_data.node);
            if (row_data.kids) arrow(c, s, ar, open, if (selected and (tr.focused or tr.flat)) ink else t.text_dim);
            var x = ar.right + s.px(2);
            if (src.icon) |icf| if (icf(src.ctx, row_data.node, open)) |kind| {
                const isz = rh - s.px(4);
                gdi.icons.draw(c, t, kind, Rect.xywh(x, y + @divFloor(rh - isz, 2), isz, isz), false);
                x += isz + s.px(6);
            };
            u.textMid(c, f, .{ .left = x, .top = row.top, .right = row.right - s.px(2), .bottom = row.bottom }, x, src.label(src.ctx, row_data.node, &buf), ink);
        }
        if (tr.barRect(u)) |br| sb.draw(c, br, true, tr.barOf(u), .none, if (tr.thumb != null) .thumb else .none, t, s);
    }

    // ">" closed, "v" open
    fn arrow(c: *gdi.Canvas, s: gdi.Scale, r: Rect, open: bool, ink: u32) void {
        const cx: f32 = @as(f32, @floatFromInt(r.left + @divFloor(r.width(), 2))) + 0.5;
        const cy: f32 = @as(f32, @floatFromInt(r.top + @divFloor(r.height(), 2))) + 0.5;
        const h: f32 = @floatFromInt(s.px(3));
        const w = @max(1.25, s.size(1.5));
        if (open) {
            c.polyline(&.{ .{ cx - h, cy - h / 2 }, .{ cx, cy + h / 2 }, .{ cx + h, cy - h / 2 } }, w, ink);
        } else c.polyline(&.{ .{ cx - h / 2, cy - h }, .{ cx + h / 2, cy }, .{ cx - h / 2, cy + h } }, w, ink);
    }

    // EVENTS

    fn toggle(tr: *Tree, k: usize) Result {
        const node = tr.rows.items[k].node;
        if (!tr.rows.items[k].kids) return .none;
        const was = tr.open.contains(node);
        tr.setOpen(node, !was);
        return if (was) .{ .closed = node } else .{ .opened = node };
    }

    fn selectRow(tr: *Tree, u: *uikit.Ui, k: usize) Result {
        tr.reveal(u, k);
        const node = tr.rows.items[k].node;
        if (tr.sel == node) return .redraw;
        tr.sel = node;
        return .{ .changed = node };
    }

    pub fn event(tr: *Tree, e: zwin.Event, u: *uikit.Ui) Result {
        const K = zwin.EventKind;
        switch (e.kind) {
            K.button_down => {
                const inside = tr.rect.contains(e.x, e.y);
                const was = tr.focused;
                tr.focused = inside;
                if (!inside or e.a != 1) return if (was != tr.focused) .redraw else .none;
                if (tr.barRect(u)) |br| if (br.contains(e.x, e.y)) {
                    const b = tr.barOf(u);
                    const top: isize = @intCast(tr.top);
                    const page: isize = @intCast(tr.shown(u));
                    switch (sb.hit(br, true, b, u.s, e.x, e.y)) {
                        .up => tr.scrollTo(u, top - 1),
                        .down => tr.scrollTo(u, top + 1),
                        .page_up => tr.scrollTo(u, top - page),
                        .page_down => tr.scrollTo(u, top + page),
                        .thumb => tr.thumb = e.y - sb.geo(br, true, b, u.s).thumb.top,
                        .none => {},
                    }
                    return .redraw;
                };
                const k = tr.rowAt(u, e.x, e.y) orelse return .redraw;
                const now = zdos.millis();
                const double = tr.last_click.row == k and now - tr.last_click.at < 500;
                tr.last_click = .{ .row = k, .at = now };
                if (tr.rows.items[k].kids and tr.arrowRect(u, k).contains(e.x, e.y)) return tr.toggle(k);
                if (double) {
                    tr.last_click = .{};
                    const node = tr.rows.items[k].node;
                    tr.sel = node;
                    if (tr.rows.items[k].kids) _ = tr.toggle(k);
                    return .{ .activate = node };
                }
                return tr.selectRow(u, k);
            },
            K.button_up => {
                if (tr.thumb == null) return .none;
                tr.thumb = null;
                return .redraw;
            },
            K.mouse_move => {
                if (tr.thumb) |grab| {
                    const br = tr.barRect(u) orelse return .none;
                    const b = tr.barOf(u);
                    const g = sb.geo(br, true, b, u.s);
                    tr.scrollTo(u, sb.posAt(br, true, b, u.s, e.y - grab - g.track.top));
                    return .redraw;
                }
                const h = tr.rowAt(u, e.x, e.y);
                if (h == tr.hot) return .none;
                tr.hot = h;
                return .redraw;
            },
            K.mouse_leave => {
                if (tr.hot == null) return .none;
                tr.hot = null;
                return .redraw;
            },
            K.wheel => {
                if (!tr.rect.contains(e.x, e.y)) return .none;
                const d: i32 = @bitCast(e.a);
                tr.scrollTo(u, @as(isize, @intCast(tr.top)) - 3 * d);
                return .redraw;
            },
            K.key_down => {
                if (!tr.focused) return .none;
                return tr.key(u, e.a);
            },
            else => return .none,
        }
    }

    fn key(tr: *Tree, u: *uikit.Ui, code: u32) Result {
        const n = tr.rows.items.len;
        if (n == 0) return .none;
        const cur: ?usize = if (tr.sel) |s| tr.rowOf(s) else null;
        const page = tr.shown(u) -| 1;
        switch (code) {
            0xE048 => return tr.selectRow(u, if (cur) |c| c -| 1 else 0),
            0xE050 => return tr.selectRow(u, if (cur) |c| @min(c + 1, n - 1) else 0),
            0xE049 => return tr.selectRow(u, (cur orelse 0) -| @max(1, page)),
            0xE051 => return tr.selectRow(u, @min((cur orelse 0) + @max(1, page), n - 1)),
            0xE047 => return tr.selectRow(u, 0),
            0xE04F => return tr.selectRow(u, n - 1),
            // Right: open, else to the first child
            0xE04D => {
                const c = cur orelse return tr.selectRow(u, 0);
                const r = tr.rows.items[c];
                if (!r.kids) return .none;
                if (!tr.open.contains(r.node)) return tr.toggle(c);
                return if (c + 1 < n) tr.selectRow(u, c + 1) else .none;
            },
            // Left: close, else to the parent
            0xE04B => {
                const c = cur orelse return .none;
                const r = tr.rows.items[c];
                if (r.kids and tr.open.contains(r.node)) return tr.toggle(c);
                return if (r.parent) |p| tr.selectRow(u, p) else .none;
            },
            0x1C, 0xE01C => return if (tr.sel) |s| .{ .activate = s } else .none,
            else => return .none,
        }
    }

    // Taking the mouse now (the bar's thumb held)
    pub fn holding(tr: *const Tree) bool {
        return tr.thumb != null;
    }
};
