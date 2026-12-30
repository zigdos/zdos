// The window: saved servers on the left, a remote folder on the right
const std = @import("std");
const app = @import("app.zig");
const worker = @import("worker.zig");
const servers = @import("servers.zig");
const dialog = @import("dialog.zig");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");
const uikit = @import("../zdos/ui.zig");
const popup = @import("../zdos/popup.zig");
const filedialog = @import("../zdos/filedialog.zig");

const link = app.link;
const Rect = gdi.Rect;
const Theme = gdi.Theme;
const a = app.a;
const Entry = worker.Entry;

const Cmd = struct {
    const open: u32 = 1;
    const download: u32 = 2; // asks where to
    const upload: u32 = 3;
    const delete: u32 = 4;
    const rename: u32 = 5;
    const properties: u32 = 6;
    const new_folder: u32 = 7;
    const refresh: u32 = 8;
    const select_all: u32 = 9;
    const copy_path: u32 = 10;
    const paste: u32 = 11;
    const connect: u32 = 20;
    const disconnect: u32 = 21;
    const edit_server: u32 = 22;
    const remove_server: u32 = 23;
    const new_server: u32 = 24;
};

// The order of the entries: folders first, equal ones by name
const Sort = enum { name, size, date, mode };
const sort_id: u32 = 100;

// Dragging the scroll bar (thumb: from its top to the pointer) or the
// right edge of a column
const Drag = union(enum) { none, thumb: i32, column: usize };

// A press on an entry that may become a drag
const Press = struct { x: i32, y: i32, i: usize, alone: bool };

// What a listing does to the history
const Nav = enum { new, back, forward, reload };

const W = struct {
    win: zwin.Window = undefined,
    ui: uikit.Ui = undefined,
    path: [1024]u8 = undefined, // the folder shown
    path_len: usize = 0,
    home: [1024]u8 = undefined, // the first folder on the server
    home_len: usize = 0,
    back: std.ArrayListUnmanaged([]u8) = .empty,
    forward: std.ArrayListUnmanaged([]u8) = .empty,
    entries: std.ArrayListUnmanaged(Entry) = .empty,
    cursor: ?usize = null,
    anchor: usize = 0,
    top: usize = 0,
    sort: Sort = .name,
    descending: bool = false,
    status: [300]u8 = undefined,
    status_len: usize = 0,
    last_click: struct { i: ?usize = null, at: u64 = 0 } = .{},
    // Column widths at 96 DPI; name 0: the rest
    name_w: i32 = 0,
    size_w: i32 = 90,
    date_w: i32 = 130,
    mode_w: i32 = 90,
    drag: Drag = .none,
    press: ?Press = null,
    drop_entry: ?usize = null,
    hot_side: ?usize = null,
    // Keys go to the servers, else to the list:
    on_side: bool = false,
    side_cursor: usize = 0,
    b_back: usize = 0,
    b_forward: usize = 0,
    b_up: usize = 0,
    f_path: usize = 0,
    b_view: usize = 0,
    b_cancel: usize = 0,
    // THE CONNECTION
    server: ?usize = null,
    state: worker.State = .idle,
    // The listing awaited:
    seq: u32 = 0,
    nav: Nav = .new,
    opened: bool = false,
    // Queued or running:
    transfer: bool = false,
    // The source of a drop waits for its upload:
    drop_upload: bool = false,

    fn dir(self: *const W) []const u8 {
        return self.path[0..self.path_len];
    }

    fn connected(self: *const W) bool {
        return self.state == .connected;
    }
};

var w: W = .{};

pub fn open() !void {
    const s = app.s;
    w.ui = .{ .fonts = &app.fonts, .t = app.t, .s = s, .clipboard = &app.client };
    w.win = try app.client.create(link.name, -1, -1, s.px(760), s.px(440), 0);
    app.owner = w.win.id;
    w.ui.window = &w.win;
    w.b_back = tool("Back", .back);
    w.b_forward = tool("Forward", .forward);
    w.b_up = tool("Up", .up);
    w.f_path = w.ui.add(.{ .kind = .field });
    w.b_view = tool("Icons", .none);
    w.b_cancel = button("Cancel");
    w.on_side = true;
    setStatus("{s}", .{if (servers.count == 0) "Add a server: New server, at the left" else "Choose a server"});
    paint();
}

fn button(label: []const u8) usize {
    var x: uikit.Widget = .{ .kind = .button };
    x.set(label);
    return w.ui.add(x);
}

fn tool(name: []const u8, glyph: uikit.Glyph) usize {
    var x: uikit.Widget = .{ .kind = .button, .flat = true, .glyph = glyph };
    x.set(name);
    return w.ui.add(x);
}

fn setStatus(comptime fmt: []const u8, args: anytype) void {
    w.status_len = (std.fmt.bufPrint(&w.status, fmt, args) catch "").len;
}

fn serverLabel(k: usize, buf: []u8) []const u8 {
    return servers.list[k].label(buf);
}

// SORTING

fn sortEntries() void {
    const Ctx = struct {
        by: Sort,
        desc: bool,
        fn lt(c: @This(), x: Entry, y: Entry) bool {
            if (x.is_dir != y.is_dir) return x.is_dir;
            const order: std.math.Order = switch (c.by) {
                .name => .eq,
                .size => std.math.order(x.size, y.size),
                .date => std.math.order(x.mtime, y.mtime),
                .mode => std.math.order(x.mode orelse 0, y.mode orelse 0),
            };
            const o = if (order != .eq) order else orderNames(x.text(), y.text());
            return if (c.desc) o == .gt else o == .lt;
        }
        fn orderNames(x: []const u8, y: []const u8) std.math.Order {
            if (std.ascii.lessThanIgnoreCase(x, y)) return .lt;
            if (std.ascii.lessThanIgnoreCase(y, x)) return .gt;
            return .eq;
        }
    };
    std.mem.sort(Entry, w.entries.items, Ctx{ .by = w.sort, .desc = w.descending }, Ctx.lt);
}

// The same column again reverses; dates begin with the newest
fn sortBy(by: Sort) void {
    if (w.sort == by) w.descending = !w.descending else {
        w.sort = by;
        w.descending = by == .date;
    }
    sortEntries();
    w.cursor = null;
    paint();
}

// LAYOUT, in pixels

const bar_h = 40;
const foot_h = uikit.status_height;
const side_w = 160;

fn listRect() Rect {
    const s = app.s;
    return .{ .left = s.px(side_w), .top = s.px(bar_h), .right = w.win.surface.width, .bottom = w.win.surface.height - s.px(foot_h) };
}

fn footRect() Rect {
    const s = app.s;
    return .{ .top = w.win.surface.height - s.px(foot_h), .right = w.win.surface.width, .bottom = w.win.surface.height };
}

fn sideRect() Rect {
    const s = app.s;
    return .{ .top = s.px(bar_h), .right = s.px(side_w), .bottom = footRect().top };
}

fn icons() bool {
    return servers.icons;
}

fn layout() void {
    const s = app.s;
    w.ui.s = s;
    w.ui.t = app.t;
    const width = w.win.surface.width;
    const bh = s.px(Theme.button_height);
    const y = s.px(6);
    var x = s.px(8);
    w.ui.get(w.b_back).enabled = w.back.items.len > 0 and w.connected();
    w.ui.get(w.b_forward).enabled = w.forward.items.len > 0 and w.connected();
    w.ui.get(w.b_up).enabled = w.connected() and !std.mem.eql(u8, w.dir(), "/");
    w.ui.get(w.f_path).enabled = w.connected();
    for ([_]usize{ w.b_back, w.b_forward, w.b_up }) |i| {
        const b = w.ui.get(i);
        b.rect = Rect.xywh(x, y, bh + s.px(4), bh);
        x = b.rect.right + s.px(2);
    }
    const view = w.ui.get(w.b_view);
    view.set(if (icons()) "Details" else "Icons");
    const vw = (if (app.ui()) |ff| ff.measure(view.value()) else 40) + s.px(2 * Theme.button_padding);
    view.rect = Rect.xywh(width - s.px(8) - vw, y, vw, bh);
    w.ui.get(w.f_path).rect = .{ .left = x + s.px(4), .top = y, .right = view.rect.left - s.px(8), .bottom = y + bh };
    const foot = footRect();
    const cancel = w.ui.get(w.b_cancel);
    cancel.visible = w.transfer or w.state == .connecting;
    cancel.rect = Rect.xywh(foot.right - s.px(8 + 75), foot.top + s.px(3), s.px(75), foot.height() - s.px(5));
}

// THE COLUMNS: right edges of name, size, date, permissions

fn edges() [4]i32 {
    const s = app.s;
    const lr = listRect();
    const right = contentRight();
    const size_w = s.px(w.size_w);
    const date_w = s.px(w.date_w);
    const mode_w = s.px(w.mode_w);
    const name_w = if (w.name_w > 0) s.px(w.name_w) else @max(s.px(120), right - lr.left - size_w - date_w - mode_w);
    const e0 = lr.left + name_w;
    return .{ e0, e0 + size_w, e0 + size_w + date_w, e0 + size_w + date_w + mode_w };
}

fn columnAt(x: i32) Sort {
    const e = edges();
    if (x >= e[2]) return .mode;
    if (x >= e[1]) return .date;
    if (x >= e[0]) return .size;
    return .name;
}

fn edgeAt(x: i32) ?usize {
    const grip = app.s.px(5);
    for (edges(), 0..) |e, i| {
        if (x >= e - grip and x <= e + grip) return i;
    }
    return null;
}

fn resizeColumn(k: usize, x: i32) void {
    const s = app.s;
    const e = edges();
    const dpi: i32 = @intCast(@max(1, s.dpi));
    if (w.name_w == 0) w.name_w = @divTrunc((e[0] - listRect().left) * 96, dpi);
    const left = if (k == 0) listRect().left else e[k - 1];
    const px96 = @divTrunc((x - left) * 96, dpi);
    switch (k) {
        0 => w.name_w = @max(80, px96),
        1 => w.size_w = @max(40, px96),
        2 => w.date_w = @max(60, px96),
        else => w.mode_w = @max(50, px96),
    }
}

fn headRect() ?Rect {
    if (icons()) return null;
    const lr = listRect();
    return Rect.xywh(lr.left, lr.top, lr.width(), headH());
}

var resize_pointer = false;

fn pointerFor(x: i32, y: i32) void {
    const want = w.drag == .column or (if (headRect()) |hr| hr.contains(x, y) and edgeAt(x) != null else false);
    if (want == resize_pointer) return;
    resize_pointer = want;
    app.client.setPointer(if (want) .horizontal else .arrow) catch {};
}

// THE SCROLL BAR

fn barW() i32 {
    return app.s.px(10);
}

fn rowsTotal() usize {
    const n = w.entries.items.len;
    return if (icons()) (n + perRow() - 1) / perRow() else n;
}

fn hasBar() bool {
    return rowsTotal() > visibleRows();
}

fn contentRight() i32 {
    const r = listRect();
    return if (hasBar()) r.right - barW() else r.right;
}

fn barRect() ?Rect {
    if (!hasBar()) return null;
    const r = listRect();
    const head: i32 = if (icons()) 0 else headH();
    return .{ .left = r.right - barW(), .top = r.top + head, .right = r.right, .bottom = r.bottom };
}

fn maxTop() usize {
    return rowsTotal() -| visibleRows();
}

fn setTop(top: isize) void {
    w.top = @intCast(std.math.clamp(top, 0, @as(isize, @intCast(maxTop()))));
}

fn thumbRect() ?Rect {
    const b = barRect() orelse return null;
    const total: i32 = @intCast(rowsTotal());
    const vis: i32 = @intCast(visibleRows());
    const track = b.height();
    const len = @max(app.s.px(24), @divFloor(track * vis, @max(1, total)));
    const most: i32 = @intCast(@max(1, maxTop()));
    const y = b.top + @divFloor((track - len) * @as(i32, @intCast(w.top)), most);
    return .{ .left = b.left + app.s.px(2), .top = y, .right = b.right - app.s.px(2), .bottom = y + len };
}

fn dragThumb(y: i32) void {
    const b = barRect() orelse return;
    const th = thumbRect() orelse return;
    const room = b.height() - th.height();
    if (room <= 0) return;
    const at = std.math.clamp(y - b.top, 0, room);
    setTop(@divFloor(at * @as(i32, @intCast(maxTop())) + @divFloor(room, 2), room));
}

fn rowH() i32 {
    return app.s.px(Theme.row_height);
}

fn headH() i32 {
    const f = app.ui() orelse return app.s.px(Theme.row_height + 3);
    return f.height() + app.s.px(8);
}

fn cell() [2]i32 {
    return .{ app.s.px(96), app.s.px(88) };
}

fn perRow() usize {
    const r = listRect();
    return @intCast(@max(1, @divFloor(r.width() - app.s.px(8) - barW(), cell()[0])));
}

fn visibleRows() usize {
    const r = listRect();
    const h = if (icons()) cell()[1] else rowH();
    const head: i32 = if (icons()) 0 else headH();
    return @intCast(@max(1, @divFloor(r.height() - head - app.s.px(4), h)));
}

fn itemRect(i: usize) ?Rect {
    const r = listRect();
    const s = app.s;
    if (icons()) {
        const per = perRow();
        const row = i / per;
        if (row < w.top or row >= w.top + visibleRows()) return null;
        const c = cell();
        return Rect.xywh(r.left + s.px(4) + @as(i32, @intCast(i % per)) * c[0], r.top + s.px(4) + @as(i32, @intCast(row - w.top)) * c[1], c[0], c[1]);
    }
    if (i < w.top or i >= w.top + visibleRows()) return null;
    return Rect.xywh(r.left, r.top + headH() + @as(i32, @intCast(i - w.top)) * rowH(), contentRight() - r.left, rowH());
}

fn bytesText(buf: []u8, size: u64) []const u8 {
    const units = [_][]const u8{ "B", "KB", "MB", "GB", "TB" };
    var v: f64 = @floatFromInt(size);
    var u: usize = 0;
    while (v >= 1024 and u < units.len - 1) : (u += 1) v /= 1024;
    if (u == 0) return std.fmt.bufPrint(buf, "{d} B", .{size}) catch "";
    return std.fmt.bufPrint(buf, "{d:.1} {s}", .{ v, units[u] }) catch "";
}

// By name, else a program if it may run
fn kindOf(e: *const Entry) gdi.icons.Kind {
    if (e.is_dir) return .folder;
    const kind = gdi.icons.kindOf(e.text());
    if (kind == .file) if (e.mode) |m| if (m & 0o111 != 0 and m & 0o170000 != 0o120000) return .program;
    return kind;
}

// THE SERVERS: a row each, then New server

fn sideRows() usize {
    return servers.count + 1;
}

fn sideRowRect(k: usize) Rect {
    const s = app.s;
    const side = sideRect();
    return Rect.xywh(s.px(6), side.top + s.px(6) + @as(i32, @intCast(k)) * (rowH() + s.px(2)), side.width() - s.px(12), rowH());
}

fn sideAt(x: i32, y: i32) ?usize {
    if (!sideRect().contains(x, y)) return null;
    for (0..sideRows()) |k| {
        if (sideRowRect(k).contains(x, y)) return k;
    }
    return null;
}

fn paintSide(c: *gdi.Canvas, f: *gdi.Font) void {
    const t = app.t;
    const s = app.s;
    const side = sideRect();
    c.fill(side, t.panel);
    for (0..sideRows()) |k| {
        const r = sideRowRect(k);
        if (r.bottom > side.bottom) break;
        const here = w.server == k and w.state != .idle;
        const hot = w.hot_side == k;
        const rad: f32 = @floatFromInt(s.px(Theme.radius));
        if (here) c.fillRound(r, rad, t.selection) else if (hot) c.fillRound(r, rad, uikit.flatHover(t));
        if (w.on_side and w.ui.focus == null and w.ui.cues and w.side_cursor == k) c.frameRound(r, rad, @floatFromInt(s.line(1)), t.focus);
        const ink = if (here) t.selection_text else t.text;
        if (k == servers.count) {
            // New server: a plus, dim:
            const cx: f32 = @floatFromInt(r.left + s.px(14));
            const cy: f32 = @floatFromInt(r.top + @divFloor(r.height(), 2));
            const k5: f32 = @floatFromInt(s.px(5));
            const lw = @max(1.25, s.size(1.25));
            c.polyline(&.{ .{ cx - k5, cy }, .{ cx + k5, cy } }, lw, t.text_dim);
            c.polyline(&.{ .{ cx, cy - k5 }, .{ cx, cy + k5 } }, lw, t.text_dim);
            app.textIn(c, f, r, r.left + s.px(30), "New server", t.text_dim);
            continue;
        }
        const isz = s.px(16);
        gdi.icons.draw(c, t, .drive, Rect.xywh(r.left + s.px(6), r.top + @divFloor(r.height() - isz, 2), isz, isz), false);
        var lb: [300]u8 = undefined;
        const dot = s.px(6);
        app.textIn(c, f, .{ .left = r.left, .top = r.top, .right = r.right - dot - s.px(8), .bottom = r.bottom }, r.left + s.px(30), serverLabel(k, &lb), ink);
        if (w.server == k) {
            const color = switch (w.state) {
                .connected => t.success,
                .connecting => t.warning,
                .failed => t.error_,
                .idle => continue,
            };
            const d = Rect.xywh(r.right - s.px(6) - dot, r.top + @divFloor(r.height() - dot, 2), dot, dot);
            c.fillRound(d, @floatFromInt(@divFloor(dot, 2)), color);
        }
    }
}

fn paintSideOnly() void {
    paintIn(sideRect());
}

// PAINTING

fn paint() void {
    paintIn(null);
}

fn paintIn(part: ?Rect) void {
    layout();
    const t = app.t;
    const s = app.s;
    var only = gdi.Region.init(a);
    defer only.deinit();
    if (part) |r| only.set(r) catch return;
    var c = gdi.Canvas.init(&w.win.surface, if (part != null) &only else null);
    const all = w.win.surface.bounds();
    c.fill(all, t.background);
    const f = app.ui() orelse return;
    paintSide(&c, f);
    c.fill(.{ .top = s.px(bar_h) - s.line(1), .right = all.right, .bottom = s.px(bar_h) }, t.border);
    const side = sideRect();
    c.fill(.{ .left = side.right, .top = s.px(bar_h), .right = side.right + s.line(1), .bottom = side.bottom }, t.border);
    const lr = listRect();
    c.fill(lr, t.list);
    const has_focus = w.ui.focus == null and !w.on_side;
    if (!icons()) {
        const head = Rect.xywh(lr.left, lr.top, lr.width(), headH());
        c.fill(head, t.background);
        c.fill(.{ .left = head.left, .top = head.bottom - s.line(1), .right = head.right, .bottom = head.bottom }, t.border);
        const e = edges();
        const cols = [_]struct { x: i32, right: i32, name: []const u8, by: Sort }{
            .{ .x = head.left + s.px(34), .right = e[0], .name = "Name", .by = .name },
            .{ .x = e[0] + s.px(8), .right = e[1], .name = "Size", .by = .size },
            .{ .x = e[1] + s.px(8), .right = e[2], .name = "Modified", .by = .date },
            .{ .x = e[2] + s.px(8), .right = e[3], .name = "Permissions", .by = .mode },
        };
        for (cols) |col| {
            c.fill(.{ .left = col.right - s.line(1), .top = head.top + s.px(5), .right = col.right, .bottom = head.bottom - s.px(5) }, t.border);
            const cr = Rect{ .left = head.left, .top = head.top, .right = col.right - s.px(4), .bottom = head.bottom };
            app.textIn(&c, f, cr, col.x, col.name, t.text);
            if (w.sort != col.by) continue;
            // Up: ascending; down: descending:
            const ax: f32 = @floatFromInt(col.x + f.measure(col.name) + s.px(9));
            const ay = @as(f32, @floatFromInt(head.top + @divFloor(head.height(), 2))) + 0.5;
            const k: f32 = @floatFromInt(s.px(3));
            const d: f32 = if (w.descending) 1 else -1;
            c.polyline(&.{ .{ ax - k, ay - d * k / 2 }, .{ ax, ay + d * k / 2 }, .{ ax + k, ay - d * k / 2 } }, @max(1.25, s.size(1.25)), t.text_dim);
        }
    }
    for (w.entries.items, 0..) |*e, i| {
        const r = itemRect(i) orelse continue;
        const sel = e.selected;
        const ink = if (sel) t.selection_text else t.text;
        const rad: f32 = @floatFromInt(s.px(Theme.radius));
        if (sel) c.fillRound(r.inset(s.px(1)), rad, t.selection);
        if (w.drop_entry == i) c.frameRound(r.inset(s.px(1)), rad, @floatFromInt(s.line(2)), t.focus);
        if (w.cursor == i and has_focus and w.ui.cues) c.frameRound(r.inset(s.px(1)), rad, @floatFromInt(s.line(1)), t.focus);
        const kind = kindOf(e);
        if (icons()) {
            const isz = s.px(44);
            gdi.icons.draw(&c, t, kind, Rect.xywh(r.left + @divFloor(r.width() - isz, 2), r.top + s.px(6), isz, isz), e.is_link);
            const lab = Rect{ .left = r.left + s.px(2), .top = r.top + s.px(54), .right = r.right - s.px(2), .bottom = r.bottom - s.px(4) };
            const sf = app.font(Theme.small_size, t.text_weight) orelse f;
            app.textIn(&c, sf, lab, lab.left + @max(0, @divFloor(lab.width() - sf.measure(e.text()), 2)), e.text(), ink);
            continue;
        }
        const isz = s.px(18);
        gdi.icons.draw(&c, t, kind, Rect.xywh(r.left + s.px(8), r.top + @divFloor(r.height() - isz, 2), isz, isz), e.is_link);
        const ed = edges();
        const clip = struct {
            fn to(rr: Rect, left: i32, right: i32) Rect {
                return .{ .left = @max(rr.left, left), .top = rr.top, .right = @min(rr.right, right), .bottom = rr.bottom };
            }
        }.to;
        const dim = if (sel) ink else t.text_dim;
        app.textIn(&c, f, clip(r, r.left, ed[0] - s.px(8)), r.left + s.px(34), e.text(), ink);
        var sb: [32]u8 = undefined;
        app.textIn(&c, f, clip(r, ed[0], ed[1] - s.px(8)), ed[0] + s.px(8), if (e.is_dir) "" else bytesText(&sb, e.size), dim);
        var tb: [32]u8 = undefined;
        if (e.mtime != 0) {
            const tm = app.local.fromUnix(e.mtime);
            const when = std.fmt.bufPrint(&tb, "{d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}", .{ tm.year, tm.month, tm.day, tm.hour, tm.minute }) catch "";
            app.textIn(&c, f, clip(r, ed[1], ed[2] - s.px(8)), ed[1] + s.px(8), when, dim);
        }
        var mb: [16]u8 = undefined;
        if (e.mode) |m| app.textIn(&c, f, clip(r, ed[2], ed[3] - s.px(8)), ed[2] + s.px(8), app.modeText(&mb, m, e.is_dir), dim);
    }
    if (barRect()) |b| {
        c.fill(b, t.list);
        if (thumbRect()) |th| c.fillRound(th, @floatFromInt(@divFloor(th.width(), 2)), if (w.drag == .thumb) t.text_dim else t.border);
    }
    // The status bar:
    const foot = footRect();
    if (w.transfer) {
        w.ui.statusBar(&c, foot, &.{});
        const p = worker.progress();
        var lb: [200]u8 = undefined;
        const verb = switch (p.kind) {
            .delete => "Deleting",
            .upload => "Sending",
            else => "Getting",
        };
        const label = if (p.count == 0) std.fmt.bufPrint(&lb, "{s}...", .{verb}) catch "" else std.fmt.bufPrint(&lb, "{s} {d} of {d}: {s}", .{ verb, p.index, p.count, p.label() }) catch "";
        const text_r = Rect{ .left = foot.left + s.px(10), .top = foot.top, .right = foot.left + @divFloor(foot.width(), 2), .bottom = foot.bottom };
        app.textIn(&c, f, text_r, text_r.left, label, t.text);
        const cancel = w.ui.get(w.b_cancel).rect;
        const bh = s.px(8);
        const br = Rect{ .left = text_r.right + s.px(8), .top = foot.top + @divFloor(foot.height() - bh, 2), .right = cancel.left - s.px(12), .bottom = foot.top + @divFloor(foot.height() - bh, 2) + bh };
        w.ui.progressBar(&c, br, if (p.total == 0) 0 else @as(f32, @floatFromInt(p.done)) / @as(f32, @floatFromInt(p.total)), true);
    } else {
        var sb: [64]u8 = undefined;
        const sel = selectionText(&sb);
        const status = w.status[0..w.status_len];
        if (sel.len == 0) w.ui.statusBar(&c, foot, &.{.{ .text = status }}) else w.ui.statusBar(&c, foot, &.{ .{ .text = status }, .{ .text = sel, .width = 200 } });
    }
    w.ui.draw(&c);
    app.client.present(&w.win, if (part) |r| r.intersect(all) else all) catch {};
}

fn selectionText(buf: []u8) []const u8 {
    var n: usize = 0;
    var bytes: u64 = 0;
    for (w.entries.items) |e| {
        if (!e.selected) continue;
        n += 1;
        if (!e.is_dir) bytes += e.size;
    }
    if (n == 0) return "";
    var sb: [32]u8 = undefined;
    return std.fmt.bufPrint(buf, "{d} selected, {s}", .{ n, bytesText(&sb, bytes) }) catch "";
}

fn countStatus() void {
    setStatus("{d} items", .{w.entries.items.len});
}

pub fn relayout() void {
    app.client.refresh(&w.win) catch {};
    paint();
}

// The caret blinks; a transfer's progress shows
pub fn tick() void {
    const now = zdos.millis();
    if (w.ui.tick(now)) return paint();
    if (w.transfer) return paintIn(footRect());
    const fi = w.ui.focus orelse return;
    if (w.ui.get(fi).kind != .field) return;
    w.ui.blink = !w.ui.blink;
    paintIn(w.ui.caretArea());
}

// CONNECTING AND LISTING

// first: the folder to open, "" for the home
fn connect(k: usize, first: []const u8) void {
    if (k >= servers.count) return;
    if (w.transfer) {
        setStatus("A transfer runs: cancel it first", .{});
        return paint();
    }
    // Already connected: to the home:
    if (w.server == k and w.connected()) {
        var hb: [1024]u8 = undefined;
        @memcpy(hb[0..w.home_len], w.home[0..w.home_len]);
        return go(hb[0..w.home_len], .new);
    }
    w.server = k;
    w.state = .connecting;
    clearFolder();
    var lb: [300]u8 = undefined;
    setStatus("Connecting to {s}...", .{serverLabel(k, &lb)});
    app.client.setTitle(&w.win, serverLabel(k, &lb)) catch {};
    var sv = servers.list[k];
    if (first.len > 0) sv.dir.set(first);
    worker.queue(.{ .kind = .connect, .server = sv });
    paint();
}

// scheme://[USER@]HOST[:PORT][/FOLDER]
pub fn openAddress(address: []const u8) void {
    const head = link.scheme ++ "://";
    if (!std.ascii.startsWithIgnoreCase(address, head)) {
        setStatus("Not an address: {s}HOST/FOLDER", .{head});
        return paint();
    }
    var buf: [600]u8 = undefined;
    const n = @min(address.len - head.len, buf.len);
    @memcpy(buf[0..n], address[head.len..][0..n]);
    const text = std.Uri.percentDecodeInPlace(buf[0..n]);
    const slash = std.mem.indexOfScalar(u8, text, '/') orelse text.len;
    var place = text[0..slash];
    var sv: servers.Server = .{ .given = true };
    if (std.mem.lastIndexOfScalar(u8, place, '@')) |k| {
        sv.user.set(place[0..k]);
        place = place[k + 1 ..];
    }
    if (std.mem.lastIndexOfScalar(u8, place, ':')) |k| {
        sv.port = std.fmt.parseInt(u16, place[k + 1 ..], 10) catch link.port;
        place = place[0..k];
    }
    if (place.len == 0) return;
    sv.host.set(place);
    const at = servers.find(place, sv.port) orelse servers.add(sv) orelse return;
    connect(at, if (text.len > slash + 1) text[slash..] else "");
}

fn disconnect() void {
    if (w.state == .idle) return;
    worker.cancel();
    worker.queue(.{ .kind = .disconnect });
}

fn clearFolder() void {
    w.entries.clearRetainingCapacity();
    for (w.back.items) |b| a.free(b);
    w.back.clearRetainingCapacity();
    for (w.forward.items) |b| a.free(b);
    w.forward.clearRetainingCapacity();
    w.path_len = 0;
    w.opened = false;
    w.cursor = null;
    w.top = 0;
    w.ui.get(w.f_path).set("");
}

// The folder shows when its listing comes
fn go(path: []const u8, nav: Nav) void {
    if (!w.connected() or path.len == 0) return;
    w.seq +%= 1;
    w.nav = nav;
    worker.queue(.{ .kind = .list, .path = worker.dupe(path), .seq = w.seq });
}

fn reload() void {
    if (w.opened) go(w.dir(), .reload);
}

fn up() void {
    if (!w.connected() or std.mem.eql(u8, w.dir(), "/")) return;
    const parent = app.remoteDir(w.dir());
    var copy: [1024]u8 = undefined;
    @memcpy(copy[0..parent.len], parent);
    go(copy[0..parent.len], .new);
}

fn goBack() void {
    const prev = w.back.pop() orelse return;
    defer a.free(prev);
    go(prev, .back);
}

fn goForward() void {
    const nxt = w.forward.pop() orelse return;
    defer a.free(nxt);
    go(nxt, .forward);
}

// A reload keeps the selection
fn showListing(path: []const u8, entries: []Entry) void {
    const same = w.opened and std.mem.eql(u8, path, w.dir());
    var was: std.StringHashMapUnmanaged(void) = .empty;
    defer {
        var it = was.keyIterator();
        while (it.next()) |k| a.free(k.*);
        was.deinit(a);
    }
    var cb: [256]u8 = undefined;
    var focused: ?[]const u8 = null;
    if (same) {
        for (w.entries.items) |*e| {
            if (e.selected) was.put(a, a.dupe(u8, e.text()) catch continue, {}) catch {};
        }
        if (w.cursor) |c| if (c < w.entries.items.len) {
            const n = w.entries.items[c].text();
            @memcpy(cb[0..n.len], n);
            focused = cb[0..n.len];
        };
    }
    if (!same and w.opened) {
        const copy = a.dupe(u8, w.dir()) catch null;
        switch (w.nav) {
            .back => if (copy) |c| w.forward.append(a, c) catch a.free(c),
            .forward => if (copy) |c| w.back.append(a, c) catch a.free(c),
            .new => {
                if (copy) |c| w.back.append(a, c) catch a.free(c);
                for (w.forward.items) |f| a.free(f);
                w.forward.clearRetainingCapacity();
            },
            .reload => if (copy) |c| a.free(c),
        }
    }
    w.opened = true;
    w.path_len = @min(path.len, w.path.len);
    @memcpy(w.path[0..w.path_len], path[0..w.path_len]);
    w.ui.get(w.f_path).set(w.dir());
    if (w.ui.focus == w.f_path) w.ui.focus = null;
    w.entries.clearRetainingCapacity();
    w.entries.appendSlice(a, entries) catch {};
    for (w.entries.items) |*e| e.selected = was.contains(e.text());
    w.cursor = null;
    if (!same) w.top = 0;
    w.drop_entry = null;
    w.press = null;
    sortEntries();
    w.top = @min(w.top, maxTop());
    if (focused) |n| for (w.entries.items, 0..) |*e, i| {
        if (std.mem.eql(u8, e.text(), n)) w.cursor = i;
    };
    const base = app.remoteBase(w.dir());
    app.client.setTitle(&w.win, if (base.len > 0) base else w.dir()) catch {};
    countStatus();
    paint();
}

// RESULTS OF THE WORKER

pub fn result(r: *worker.Result) void {
    switch (r.kind) {
        .state => {
            w.state = r.state;
            var lb: [300]u8 = undefined;
            const name = if (w.server) |k| serverLabel(k, &lb) else "";
            switch (r.state) {
                .connecting => setStatus("Connecting to {s}...", .{name}),
                .connected => {
                    w.home_len = @min(r.text.len, w.home.len);
                    @memcpy(w.home[0..w.home_len], r.text[0..w.home_len]);
                    setStatus("Connected to {s}", .{name});
                    w.on_side = false;
                    go(w.home[0..w.home_len], .new);
                },
                .failed => {
                    connectionOver();
                    setStatus("{s}", .{r.text});
                    if (r.text.len > 0 and !std.mem.eql(u8, r.text, "Canceled")) {
                        var tb: [300]u8 = undefined;
                        dialog.info(std.fmt.bufPrint(&tb, "{s}", .{name}) catch link.name, r.text);
                    }
                    app.client.setTitle(&w.win, link.name) catch {};
                },
                .idle => {
                    connectionOver();
                    setStatus("Disconnected", .{});
                    app.client.setTitle(&w.win, link.name) catch {};
                },
            }
            paint();
        },
        .listing => {
            if (r.seq != w.seq) return;
            if (r.failed > 0) {
                if (r.text.len > 0) setStatus("{s}: {s}", .{ r.path, r.text });
                // The path bar shows the old folder again:
                w.ui.get(w.f_path).set(w.dir());
                return paint();
            }
            showListing(r.path, r.entries);
        },
        .notice => {
            setStatus("{s}", .{firstLine(r.text)});
            paint();
        },
        .question => ask(),
        .props => dialog.pairs("Properties", r.text),
        .done => done(r),
    }
}

// Tells what waited for a transfer that is gone too
fn connectionOver() void {
    w.transfer = false;
    if (own.fetching) dragFetched(true);
    if (w.drop_upload) {
        w.drop_upload = false;
        app.client.dragDone(w.win.id);
    }
    clearFolder();
}

fn firstLine(text: []const u8) []const u8 {
    return text[0 .. std.mem.indexOfScalar(u8, text, '\n') orelse text.len];
}

fn done(r: *worker.Result) void {
    if (worker.long(r.job)) {
        w.transfer = false;
        if (w.drop_upload and r.job == .upload) {
            w.drop_upload = false;
            app.client.dragDone(w.win.id);
        }
    }
    if (r.job == .download and r.purpose == .drag) dragFetched(r.stopped);
    if (r.job == .download and r.purpose == .open and r.path.len > 0) app.local.open(r.path);
    const verb: []const u8 = switch (r.job) {
        .delete => "Deleted",
        .upload => "Uploaded",
        .download => "Downloaded",
        .move => "Moved",
        .rename => "Renamed",
        .mkdir => "Made the folder",
        else => "Done",
    };
    if (r.stopped) {
        setStatus("Canceled", .{});
    } else if (r.failed == 0) {
        setStatus("{s}", .{verb});
    } else if (r.failed == 1) {
        setStatus("{s}", .{firstLine(r.text)});
    } else {
        setStatus("{d} items failed", .{r.failed});
    }
    if (r.failed > 1) {
        var tb: [64]u8 = undefined;
        dialog.info(std.fmt.bufPrint(&tb, "{d} items failed", .{r.failed}) catch "Failed", r.text);
    }
    // The folder changed:
    switch (r.job) {
        .delete, .upload, .move, .rename, .mkdir => reload(),
        else => {},
    }
    paint();
}

// QUESTIONS OF THE WORKER

const Ask = struct {
    const secret: usize = 1;
    const yes: usize = 2;
    const overwrite: usize = 3;
};

fn ask() void {
    const q = &worker.question;
    switch (q.kind) {
        .secret => {
            const d = dialog.new(q.titleText(), 400, q.body(), true, asked) orelse return worker.answer(false, "", .cancel, false);
            d.tag = Ask.secret;
            d.addRow("", "", !q.echo);
            d.addButton("OK");
            d.addButton("Cancel");
            dialog.show(d);
        },
        .yes => {
            const d = dialog.new(q.titleText(), 440, q.body(), true, asked) orelse return worker.answer(false, "", .cancel, false);
            d.tag = Ask.yes;
            d.addButton(q.okText());
            d.addButton("Cancel");
            dialog.show(d);
        },
        .overwrite => {
            const d = dialog.new(q.titleText(), 440, q.body(), true, asked) orelse return worker.answer(false, "", .cancel, false);
            d.tag = Ask.overwrite;
            d.addCheck("Do this for the rest");
            d.addButton("Replace");
            d.addButton("Keep both");
            d.addButton("Skip");
            d.addButton("Cancel");
            dialog.show(d);
        },
    }
}

fn asked(d: *dialog.Dialog, b: ?usize) void {
    switch (d.tag) {
        Ask.secret => {
            const f = d.ui.get(d.rows[0].field);
            const text = f.value();
            worker.answer(b == 0, if (b == 0) text else "", if (b == 0) .replace else .cancel, false);
            // Wipes the typed secret:
            std.crypto.secureZero(u8, &f.text);
            f.len = 0;
        },
        Ask.yes => worker.answer(b == 0, "", if (b == 0) .replace else .cancel, false),
        Ask.overwrite => {
            const choice: worker.Choice = if (b) |k| switch (k) {
                0 => .replace,
                1 => .keep,
                2 => .skip,
                else => .cancel,
            } else .cancel;
            worker.answer(choice != .cancel, "", choice, d.checked());
        },
        else => {},
    }
}

// SELECTION

fn hitEntry(x: i32, y: i32) ?usize {
    for (w.entries.items, 0..) |_, i| {
        if (itemRect(i)) |r| if (r.contains(x, y)) return i;
    }
    return null;
}

fn selectOnly(i: ?usize) void {
    for (w.entries.items) |*e| e.selected = false;
    if (i) |k| w.entries.items[k].selected = true;
}

fn clickSelect(i: usize, ctrl: bool, shift: bool) void {
    if (shift) {
        if (!ctrl) selectOnly(null);
        const lo = @min(w.anchor, i);
        const hi = @max(w.anchor, i);
        for (w.entries.items[lo .. hi + 1]) |*e| e.selected = true;
    } else if (ctrl) {
        w.entries.items[i].selected = !w.entries.items[i].selected;
        w.anchor = i;
    } else {
        selectOnly(i);
        w.anchor = i;
    }
    w.cursor = i;
    scrollTo(i);
    countStatus();
}

fn scrollTo(k: usize) void {
    const unit = if (icons()) perRow() else 1;
    const row = k / unit;
    if (row < w.top) w.top = row;
    if (row >= w.top + visibleRows()) w.top = row + 1 - visibleRows();
}

// Remote paths, for the caller to freeList
fn selection() [][]u8 {
    var list: std.ArrayListUnmanaged([]u8) = .empty;
    for (w.entries.items) |*e| {
        if (!e.selected) continue;
        var pb: [1300]u8 = undefined;
        const p = a.dupe(u8, app.remoteJoin(&pb, w.dir(), e.text())) catch continue;
        list.append(a, p) catch a.free(p);
    }
    return list.toOwnedSlice(a) catch &.{};
}

fn freeList(list: [][]u8) void {
    for (list) |p| a.free(p);
    if (list.len > 0) a.free(list);
}

fn selectedCount() usize {
    var n: usize = 0;
    for (w.entries.items) |e| n += @intFromBool(e.selected);
    return n;
}

// TRANSFERS: one at a time

fn canTransfer() bool {
    if (!w.connected()) return false;
    if (w.transfer) {
        setStatus("Another transfer runs", .{});
        paint();
        return false;
    }
    return true;
}

fn startTransfer(j: worker.Job) void {
    w.transfer = true;
    worker.queue(j);
    paint();
}

fn openEntry(i: usize) void {
    const e = &w.entries.items[i];
    var pb: [1300]u8 = undefined;
    const p = app.remoteJoin(&pb, w.dir(), e.text());
    if (e.is_dir) {
        var copy: [1300]u8 = undefined;
        @memcpy(copy[0..p.len], p);
        return go(copy[0..p.len], .new);
    }
    // Download, then open:
    if (!canTransfer()) return;
    var tb: [300]u8 = undefined;
    const one = [_][]const u8{p};
    startTransfer(.{ .kind = .download, .path = worker.dupe(app.local.openTemp(&tb)), .items = worker.dupeList(&one), .purpose = .open });
}

fn upload(paths: []const []const u8, dir: []const u8) void {
    if (paths.len == 0 or !canTransfer()) return;
    startTransfer(.{ .kind = .upload, .path = worker.dupe(dir), .items = worker.dupeList(paths) });
}

// DOWNLOAD TO: Save as picks the folder, and the name of a single item
fn downloadTo() void {
    const n = selectedCount();
    if (n == 0 or !canTransfer()) return;
    var first: []const u8 = "";
    for (w.entries.items) |*e| if (e.selected) {
        first = e.text();
        break;
    };
    var nb: [256]u8 = undefined;
    var sb: [600]u8 = undefined;
    const name = app.localName(&nb, first);
    filedialog.open(app.host(), .{ .title = if (n == 1) "Download as" else "Download into the folder", .mode = .save, .start = app.join(&sb, app.home, name), .name = name }, downloadChosen);
}

fn downloadChosen(path: []const u8) void {
    if (!canTransfer()) return;
    const sel = selection();
    defer freeList(sel);
    if (sel.len == 0) return;
    const dir = app.localDir(path);
    const name = app.localBase(path);
    startTransfer(.{ .kind = .download, .path = worker.dupe(dir), .to = if (sel.len == 1) worker.dupe(name) else &.{}, .items = worker.dupeList(sel) });
}

fn uploadAsk() void {
    if (!canTransfer()) return;
    filedialog.open(app.host(), .{ .title = "Upload" }, uploadChosen);
}

fn uploadChosen(path: []const u8) void {
    const one = [_][]const u8{path};
    upload(&one, w.dir());
}

// Uploads the files on the clipboard
fn paste() void {
    var buf: [8192]u8 = undefined;
    const n = app.client.getClipboard(&buf) catch return;
    if (n > buf.len) return;
    var list: std.ArrayListUnmanaged([]const u8) = .empty;
    defer list.deinit(a);
    var it = std.mem.tokenizeAny(u8, buf[0..n], "\r\n");
    while (it.next()) |line| {
        const p = std.mem.trim(u8, line, " \t\"");
        if (!app.local.isPath(p)) continue;
        _ = zdos.stat(p) catch continue;
        list.append(a, p) catch {};
    }
    if (list.items.len == 0) {
        setStatus("No files on the clipboard", .{});
        return paint();
    }
    upload(list.items, w.dir());
}

// THE CONTEXT MENUS

fn contextMenu(hit: ?usize, x: i32, y: i32) void {
    if (!w.connected()) return;
    if (hit) |i| {
        if (!w.entries.items[i].selected) clickSelect(i, false, false);
    } else selectOnly(null);
    paint();
    const n = selectedCount();
    const sx = w.win.x + x;
    const sy = w.win.y + y;
    const free = !w.transfer;
    menu_side = null;
    if (n > 0) {
        return app.openMenu(&.{
            .{ .label = "Open\tEnter", .id = Cmd.open, .bold = true, .enabled = n == 1 },
            .{ .label = "Download to...", .id = Cmd.download, .enabled = free },
            .{ .separator = true },
            .{ .label = "Copy path\tCtrl+C", .id = Cmd.copy_path },
            .{ .separator = true },
            .{ .label = "Delete\tDelete", .id = Cmd.delete, .enabled = free },
            .{ .label = "Rename\tF2", .id = Cmd.rename, .enabled = n == 1 },
            .{ .separator = true },
            .{ .label = "Properties\tAlt+Enter", .id = Cmd.properties },
        }, sx, sy, command);
    }
    app.openMenu(&.{
        .{ .label = "New", .sub = &.{
            .{ .label = "Folder\tCtrl+Shift+N", .id = Cmd.new_folder },
        } },
        .{ .separator = true },
        .{ .label = "Upload...", .id = Cmd.upload, .enabled = free },
        .{ .label = "Paste\tCtrl+V", .id = Cmd.paste, .enabled = free },
        .{ .label = "Select all\tCtrl+A", .id = Cmd.select_all },
        .{ .label = "Refresh\tF5", .id = Cmd.refresh },
        .{ .separator = true },
        .{ .label = "Sort by", .sub = &.{
            .{ .label = "Name", .id = sort_id, .checked = w.sort == .name },
            .{ .label = "Size", .id = sort_id + 1, .checked = w.sort == .size },
            .{ .label = "Date", .id = sort_id + 2, .checked = w.sort == .date },
            .{ .label = "Permissions", .id = sort_id + 3, .checked = w.sort == .mode },
        } },
        .{ .separator = true },
        .{ .label = "Disconnect", .id = Cmd.disconnect },
        .{ .label = "Properties", .id = Cmd.properties },
    }, sx, sy, command);
}

var menu_side: ?usize = null;

fn sideMenu(k: ?usize, x: i32, y: i32) void {
    menu_side = k;
    const sx = w.win.x + x;
    const sy = w.win.y + y;
    const i = k orelse return app.openMenu(&.{.{ .label = "New server...", .id = Cmd.new_server, .bold = true }}, sx, sy, command);
    const on = w.server == i and w.state != .idle;
    app.openMenu(&.{
        .{ .label = "Connect", .id = Cmd.connect, .bold = true },
        .{ .label = "Disconnect", .id = Cmd.disconnect, .enabled = on },
        .{ .separator = true },
        .{ .label = "Edit...\tF2", .id = Cmd.edit_server },
        .{ .label = "Remove\tDelete", .id = Cmd.remove_server },
        .{ .separator = true },
        .{ .label = "New server...", .id = Cmd.new_server },
    }, sx, sy, command);
}

fn command(id: u32) void {
    if (menu_side) |k| {
        menu_side = null;
        return sideCommand(k, id);
    }
    run(id);
}

fn sideCommand(k: usize, id: u32) void {
    switch (id) {
        Cmd.connect => connect(k, ""),
        Cmd.disconnect => disconnect(),
        Cmd.edit_server => editServer(k),
        Cmd.remove_server => removeServer(k),
        Cmd.new_server => editServer(null),
        else => {},
    }
}

fn run(id: u32) void {
    if (id == Cmd.new_server) return editServer(null);
    if (!w.connected()) return;
    const sel = selection();
    defer freeList(sel);
    switch (id) {
        Cmd.open => if (w.cursor) |i| openEntry(i),
        Cmd.download => downloadTo(),
        Cmd.upload => uploadAsk(),
        Cmd.paste => paste(),
        Cmd.copy_path => if (sel.len > 0) {
            var text: std.ArrayListUnmanaged(u8) = .empty;
            defer text.deinit(a);
            for (sel, 0..) |p, i| {
                if (i > 0) text.append(a, '\n') catch {};
                text.appendSlice(a, p) catch {};
            }
            app.client.setClipboard(text.items) catch {};
            setStatus("Copied {d} paths", .{sel.len});
            paint();
        },
        Cmd.delete => deleteAsk(sel),
        Cmd.rename => if (sel.len == 1) renameAsk(sel[0]),
        Cmd.properties => {
            if (sel.len > 0) return worker.queue(.{ .kind = .props, .items = worker.dupeList(sel) });
            const here = [_][]const u8{w.dir()};
            worker.queue(.{ .kind = .props, .items = worker.dupeList(&here) });
        },
        Cmd.new_folder => newFolderAsk(),
        Cmd.refresh => reload(),
        Cmd.disconnect => disconnect(),
        Cmd.select_all => {
            for (w.entries.items) |*e| e.selected = true;
            countStatus();
            paint();
        },
        sort_id...sort_id + 3 => sortBy(@enumFromInt(id - sort_id)),
        else => {},
    }
}

// PROMPTS

const Tag = struct {
    const new_folder: usize = 10;
    const rename: usize = 11;
    const delete: usize = 12;
    const remove_server: usize = 13;
    const server: usize = 14; // + 1 + its index (0: a new one)
};

// What a prompt is about: a path, or the items to delete
var about: [1300]u8 = undefined;
var about_len: usize = 0;
var doomed: [][]u8 = &.{};
var remove_index: usize = 0;

fn setAbout(p: []const u8) void {
    about_len = @min(p.len, about.len);
    @memcpy(about[0..about_len], p[0..about_len]);
}

fn nameTaken(name: []const u8) bool {
    for (w.entries.items) |*e| {
        if (std.mem.eql(u8, e.text(), name)) return true;
    }
    return false;
}

fn newFolderAsk() void {
    var nb: [64]u8 = undefined;
    var name: []const u8 = "New folder";
    var n: u32 = 2;
    while (nameTaken(name) and n < 100) : (n += 1) name = std.fmt.bufPrint(&nb, "New folder ({d})", .{n}) catch break;
    setAbout(w.dir());
    _ = dialog.prompt("New folder", "Folder name:", name, "Make", Tag.new_folder, prompted);
}

fn renameAsk(path: []const u8) void {
    setAbout(path);
    _ = dialog.prompt("Rename", "The new name:", app.remoteBase(path), "Rename", Tag.rename, prompted);
}

fn deleteAsk(sel: []const []u8) void {
    if (sel.len == 0 or !canTransfer()) return;
    freeList(doomed);
    doomed = worker.dupeList(sel);
    var mb: [400]u8 = undefined;
    const msg = if (sel.len == 1)
        std.fmt.bufPrint(&mb, "Delete {s} from the server? It can't be undone.", .{app.remoteBase(sel[0])}) catch "Delete?"
    else
        std.fmt.bufPrint(&mb, "Delete these {d} items from the server? It can't be undone.", .{sel.len}) catch "Delete?";
    dialog.confirm("Delete", msg, "Delete", Tag.delete, prompted);
}

fn prompted(d: *dialog.Dialog, b: ?usize) void {
    if (b != 0) {
        if (d.tag == Tag.delete) {
            freeList(doomed);
            doomed = &.{};
        }
        return;
    }
    switch (d.tag) {
        Tag.new_folder, Tag.rename => {
            const name = d.field(0);
            if (name.len == 0 or std.mem.indexOfScalar(u8, name, '/') != null) return;
            const was = about[0..about_len];
            var pb: [1300]u8 = undefined;
            if (d.tag == Tag.new_folder) {
                worker.queue(.{ .kind = .mkdir, .path = worker.dupe(app.remoteJoin(&pb, was, name)) });
            } else {
                if (std.mem.eql(u8, name, app.remoteBase(was))) return;
                worker.queue(.{ .kind = .rename, .path = worker.dupe(was), .to = worker.dupe(app.remoteJoin(&pb, app.remoteDir(was), name)) });
            }
        },
        Tag.delete => {
            if (!canTransfer()) return;
            const items = doomed;
            doomed = &.{};
            startTransfer(.{ .kind = .delete, .items = items });
        },
        Tag.remove_server => {
            const k = remove_index;
            if (k >= servers.count) return;
            if (w.server == k) {
                disconnect();
                w.server = null;
            } else if (w.server) |cur| if (cur > k) {
                w.server = cur - 1;
            };
            servers.remove(k);
            w.side_cursor = @min(w.side_cursor, servers.count);
            paint();
        },
        else => {},
    }
}

// SERVERS

const key_row = if (link.has_user) 4 else 3;

fn editServer(k: ?usize) void {
    const sv: servers.Server = if (k) |i| servers.list[i] else .{};
    const d = dialog.new(if (k != null) "Edit server" else "New server", 440, "", true, serverDone) orelse return;
    d.tag = Tag.server + 1 + (k orelse std.math.maxInt(u16));
    d.addRow("Name", sv.name.get(), false);
    d.addRow("Host", sv.host.get(), false);
    var pb: [8]u8 = undefined;
    d.addRow("Port", std.fmt.bufPrint(&pb, "{d}", .{sv.port}) catch "", false);
    var ub: [64]u8 = undefined;
    if (link.has_user) d.addRow("User", if (k != null) sv.user.get() else zdos.getVar("USER", &ub) orelse "", false);
    d.addRow(link.key_label, sv.key.get(), !link.key_is_file);
    if (link.key_is_file) d.addBrowse(key_row);
    d.addRow("Folder", sv.dir.get(), false);
    d.addButton(if (k != null) "Save" else "Add");
    d.addButton("Cancel");
    dialog.show(d);
}

fn serverDone(d: *dialog.Dialog, b: ?usize) void {
    if (b != 0) return;
    var sv: servers.Server = .{};
    sv.name.set(d.field(0));
    sv.host.set(d.field(1));
    sv.port = std.fmt.parseInt(u16, d.field(2), 10) catch link.port;
    if (link.has_user) sv.user.set(d.field(3));
    sv.key.set(d.field(key_row));
    sv.dir.set(d.field(key_row + 1));
    if (sv.host.len == 0) {
        setStatus("A server needs a host", .{});
        return paint();
    }
    const k = d.tag - Tag.server - 1;
    if (k < servers.count) {
        servers.list[k] = sv;
        servers.save();
    } else if (servers.add(sv)) |i| {
        w.side_cursor = i;
    } else setStatus("No room for more servers", .{});
    paint();
}

fn removeServer(k: usize) void {
    if (k >= servers.count) return;
    var lb: [300]u8 = undefined;
    var mb: [400]u8 = undefined;
    remove_index = k;
    dialog.confirm("Remove server", std.fmt.bufPrint(&mb, "Remove {s} from the list?", .{serverLabel(k, &lb)}) catch "Remove?", "Remove", Tag.remove_server, prompted);
}

// EVENTS

pub fn event(e: zwin.Event) void {
    if (e.window != w.win.id) return;
    const K = zwin.EventKind;
    const M = zdos.Mod;
    switch (e.kind) {
        K.close => {
            app.quit = true;
            return;
        },
        K.size => {
            app.client.refresh(&w.win) catch {};
            return paint();
        },
        K.moved => {
            w.win.x = e.x;
            w.win.y = e.y;
            return;
        },
        K.button_down => if (listRect().contains(e.x, e.y)) {
            w.ui.focus = null;
            w.ui.cues = false;
            w.on_side = false;
            if (headRect()) |hr| if (hr.contains(e.x, e.y)) {
                if (e.a != 1) return;
                if (edgeAt(e.x)) |k| {
                    w.drag = .{ .column = k };
                    return;
                }
                if (e.x < contentRight()) sortBy(columnAt(e.x));
                return;
            };
            if (barRect()) |b| if (b.contains(e.x, e.y)) {
                if (e.a != 1) return;
                const th = thumbRect().?;
                if (th.contains(e.x, e.y)) {
                    w.drag = .{ .thumb = e.y - th.top };
                } else {
                    const page: isize = @intCast(@max(1, visibleRows() -| 1));
                    setTop(@as(isize, @intCast(w.top)) + if (e.y < th.top) -page else page);
                }
                return paint();
            };
            const hit = hitEntry(e.x, e.y);
            if (e.a == 2) return contextMenu(hit, e.x, e.y);
            if (e.a != 1) return;
            const ctrl = e.b & (M.left_ctrl | M.right_ctrl) != 0;
            const shift = e.b & (M.left_shift | M.right_shift) != 0;
            const alone = hit != null and !ctrl and !shift and w.entries.items[hit.?].selected;
            if (hit) |i| {
                if (alone) {
                    w.cursor = i;
                    w.anchor = i;
                } else clickSelect(i, ctrl, shift);
                w.press = .{ .x = e.x, .y = e.y, .i = i, .alone = alone };
            } else if (!ctrl and !shift) {
                selectOnly(null);
                countStatus();
            }
            const now = zdos.millis();
            if (hit != null and !ctrl and !shift and w.last_click.i == hit and now - w.last_click.at < 500) {
                w.last_click = .{};
                w.press = null;
                return openEntry(hit.?);
            }
            w.last_click = .{ .i = hit, .at = now };
            return paint();
        } else if (sideRect().contains(e.x, e.y)) {
            const k = sideAt(e.x, e.y);
            if (e.a == 2) {
                if (k) |i| return sideMenu(if (i < servers.count) i else null, e.x, e.y);
                return sideMenu(null, e.x, e.y);
            }
            if (e.a != 1) return;
            w.ui.focus = null;
            w.ui.cues = false;
            w.on_side = true;
            const i = k orelse return paint();
            w.side_cursor = i;
            if (i == servers.count) return editServer(null);
            // A click connects, but only once:
            if (w.server == i and w.state == .connecting) return paint();
            return connect(i, "");
        },
        K.wheel => if (listRect().contains(e.x, e.y)) {
            const d: i32 = @bitCast(e.a);
            setTop(@as(isize, @intCast(w.top)) - 3 * @as(isize, d));
            return paint();
        },
        K.mouse_move => switch (w.drag) {
            .none => {
                if (w.press) |p| if (@abs(e.x - p.x) > app.s.px(4) or @abs(e.y - p.y) > app.s.px(4)) return startDrag();
                pointerFor(e.x, e.y);
                hotSide(sideAt(e.x, e.y));
            },
            .thumb => |grab| {
                dragThumb(e.y - grab);
                return paint();
            },
            .column => |k| {
                resizeColumn(k, e.x);
                return paint();
            },
        },
        K.button_up => if (e.a == 1) {
            if (w.press) |p| {
                w.press = null;
                if (p.alone and p.i < w.entries.items.len) {
                    clickSelect(p.i, false, false);
                    return paint();
                }
            }
            if (w.drag != .none) {
                w.drag = .none;
                pointerFor(e.x, e.y);
                return paint();
            }
        },
        K.drag_enter, K.drag_over => return dragOver(e),
        K.drag_leave => return dragLeave(),
        K.drag_drop => return dropHere(e),
        K.drag_end => return dragEnded(e.a),
        K.drag_effect => return,
        K.mouse_leave => {
            hotSide(null);
            if (resize_pointer and w.drag == .none) {
                resize_pointer = false;
                app.client.setPointer(.arrow) catch {};
            }
        },
        K.key_down => if (keys(e.a, e.b)) return,
        else => {},
    }
    switch (w.ui.event(e)) {
        .none, .activate, .header => {},
        .redraw => if (w.ui.takeHover()) |r| paintIn(r) else paint(),
        .changed => paint(),
        .enter => if (w.ui.focus == w.f_path) {
            const want = std.mem.trim(u8, w.ui.get(w.f_path).value(), " ");
            var copy: [1024]u8 = undefined;
            const n = @min(want.len, copy.len);
            @memcpy(copy[0..n], want[0..n]);
            w.ui.focus = null;
            go(copy[0..n], .new);
            paint();
        },
        .escape => {
            w.ui.get(w.f_path).set(w.dir());
            w.ui.focus = null;
            paint();
        },
        .pressed => |i| pressed(i),
    }
}

fn hotSide(k: ?usize) void {
    if (k == w.hot_side) return;
    w.hot_side = k;
    paintSideOnly();
}

fn pressed(i: usize) void {
    if (i == w.b_back) return goBack();
    if (i == w.b_forward) return goForward();
    if (i == w.b_up) return up();
    if (i == w.b_view) {
        servers.icons = !servers.icons;
        w.top = 0;
        servers.save();
        return paint();
    }
    if (i == w.b_cancel) {
        worker.cancel();
        if (w.state == .connecting) disconnect();
    }
    paint();
}

// DRAG AND DROP. Out: files are downloaded into TEMP, copied by the
// target, and deleted when the drag ends. In: files are uploaded into
// the folder under the pointer, else into the one shown. A drag onto
// a folder of the same window moves on the server.

var own: struct {
    on: bool = false,
    items: [][]u8 = &.{}, // remote paths
    dir: [300]u8 = undefined, // in TEMP
    dir_len: usize = 0,
    fetching: bool = false,
    ended: bool = false, // the drag ended first
} = .{};
var drag_seq: u32 = 0;

fn startDrag() void {
    w.press = null;
    if (!w.connected() or own.on) return;
    if (w.transfer) {
        setStatus("Another transfer runs", .{});
        return paint();
    }
    const sel = selection();
    if (sel.len == 0) return;
    var tb: [300]u8 = undefined;
    drag_seq +%= 1;
    var db: [300]u8 = undefined;
    const dir = std.fmt.bufPrint(&db, "{s}{s}{d}", .{ app.local.ownTemp(&tb), app.local.separator, drag_seq }) catch return freeList(sel);
    var data: std.ArrayListUnmanaged(u8) = .empty;
    defer data.deinit(a);
    for (sel, 0..) |p, i| {
        if (i > 0) data.append(a, '\n') catch return freeList(sel);
        var nb: [256]u8 = undefined;
        var pb: [700]u8 = undefined;
        data.appendSlice(a, app.join(&pb, dir, app.localName(&nb, app.remoteBase(p)))) catch return freeList(sel);
    }
    const D = zwin.Drop;
    app.client.dragStart(w.win.id, data.items, D.copy | D.move, D.files) catch return freeList(sel);
    own = .{ .on = true, .items = sel, .fetching = true };
    own.dir_len = dir.len;
    @memcpy(own.dir[0..dir.len], dir);
    startTransfer(.{ .kind = .download, .path = worker.dupe(dir), .items = worker.dupeList(sel), .purpose = .drag });
    setStatus("Getting the files for the drag...", .{});
}

fn dragFetched(stopped: bool) void {
    own.fetching = false;
    app.local.dragReady(!stopped);
    if (stopped or own.ended) cleanDrag();
}

// The target has its copies
fn dragEnded(effect: u32) void {
    if (!own.on) return;
    own.on = false;
    if (effect == 0 or own.fetching) {
        if (own.fetching) worker.cancel();
        own.ended = true;
        if (!own.fetching) cleanDrag();
        return;
    }
    cleanDrag();
}

fn cleanDrag() void {
    if (app.local.drags_end and own.dir_len > 0) zdos.deleteTree(own.dir[0..own.dir_len]) catch {};
    own.dir_len = 0;
    freeList(own.items);
    own.items = &.{};
    own.ended = false;
}

// The files of a drag from elsewhere
var drag_paths: std.ArrayListUnmanaged([]u8) = .empty;
var drag_text: []u8 = &.{};

fn fetchPaths() void {
    for (drag_paths.items) |p| a.free(p);
    drag_paths.clearRetainingCapacity();
    const got = app.client.dragData(a) orelse return;
    defer a.free(got.data);
    if (got.format != zwin.Drop.files) return;
    var it = std.mem.tokenizeAny(u8, got.data, "\r\n");
    while (it.next()) |line| {
        const c = a.dupe(u8, line) catch continue;
        drag_paths.append(a, c) catch a.free(c);
    }
}

// The folder a drop would go into, which is marked
const Target = struct { dir: ?[]const u8, effect: u32 };

fn dropTarget(e: zwin.Event, buf: []u8) Target {
    w.drop_entry = null;
    const none: Target = .{ .dir = null, .effect = 0 };
    if (!w.connected() or !listRect().contains(e.x, e.y)) return none;
    if (headRect()) |hr| if (hr.contains(e.x, e.y)) return none;
    var dir: []const u8 = w.dir();
    if (hitEntry(e.x, e.y)) |i| if (w.entries.items[i].is_dir) {
        w.drop_entry = i;
        dir = app.remoteJoin(buf, w.dir(), w.entries.items[i].text());
    };
    const D = zwin.Drop;
    if (own.on) {
        // Our own items only move into another folder:
        if (w.drop_entry == null) return none;
        for (own.items) |p| {
            if (std.mem.eql(u8, p, dir) or std.mem.eql(u8, app.remoteDir(p), dir)) {
                w.drop_entry = null;
                return none;
            }
        }
        return .{ .dir = dir, .effect = D.move & e.a };
    }
    if (drag_paths.items.len == 0 or w.transfer) {
        w.drop_entry = null;
        return none;
    }
    return .{ .dir = dir, .effect = D.copy };
}

fn dragOver(e: zwin.Event) void {
    if (e.kind == zwin.EventKind.drag_enter) fetchPaths();
    const was = w.drop_entry;
    var buf: [1300]u8 = undefined;
    const r = dropTarget(e, &buf);
    app.client.dragAnswer(w.win.id, r.effect);
    if (was != w.drop_entry) paint();
}

fn dragLeave() void {
    if (w.drop_entry == null) return;
    w.drop_entry = null;
    paint();
}

fn dropHere(e: zwin.Event) void {
    var buf: [1300]u8 = undefined;
    const r = dropTarget(e, &buf);
    w.drop_entry = null;
    paint();
    const dir = r.dir orelse return app.client.dragDone(w.win.id);
    if (r.effect == 0) return app.client.dragDone(w.win.id);
    var copy: [1300]u8 = undefined;
    @memcpy(copy[0..dir.len], dir);
    if (own.on) {
        worker.queue(.{ .kind = .move, .path = worker.dupe(copy[0..dir.len]), .items = worker.dupeList(own.items) });
        return app.client.dragDone(w.win.id);
    }
    if (!canTransfer()) return app.client.dragDone(w.win.id);
    w.drop_upload = true;
    upload(drag_paths.items, copy[0..dir.len]);
}

// KEYS

// Tab goes through the bar, the servers, and the list
fn tabParts(back: bool) void {
    w.ui.cues = true;
    if (w.ui.focus != null) {
        if (w.ui.tabWithin(back)) return;
        w.ui.setFocus(null);
        w.on_side = !back;
        return;
    }
    if (w.on_side == back) {
        if (w.ui.tabWithin(back)) return;
    }
    w.on_side = !w.on_side;
    if (w.on_side) w.side_cursor = w.server orelse 0;
}

fn sideKeys(code: u32, mods: u32) bool {
    const M = zdos.Mod;
    const last = sideRows() - 1;
    switch (code) {
        0xE048 => w.side_cursor -|= 1,
        0xE050 => w.side_cursor = @min(w.side_cursor + 1, last),
        0xE047 => w.side_cursor = 0,
        0xE04F => w.side_cursor = last,
        0x1C, 0xE01C, 0x39 => if (w.side_cursor == servers.count) editServer(null) else connect(w.side_cursor, ""),
        0xE053 => removeServer(w.side_cursor),
        0x3C => if (w.side_cursor < servers.count) editServer(w.side_cursor),
        0xE052 => editServer(null), // Insert
        0xE05D => sideMenu(if (w.side_cursor < servers.count) w.side_cursor else null, @divFloor(app.s.px(side_w), 2), sideRowRect(w.side_cursor).bottom),
        else => {
            if (mods & (M.left_ctrl | M.right_ctrl) != 0 and zdos.win32.virtualKey(@truncate(code)) == 'N' and mods & (M.left_shift | M.right_shift) == 0) {
                editServer(null);
            } else return false;
        },
    }
    paint();
    return true;
}

fn keys(code: u32, mods: u32) bool {
    const M = zdos.Mod;
    if (code == 0x0F and mods & (M.left_ctrl | M.right_ctrl | M.left_alt | M.right_alt) == 0) {
        tabParts(mods & (M.left_shift | M.right_shift) != 0);
        paint();
        return true;
    }
    if (w.ui.focus) |f| if (w.ui.get(f).kind == .field) return false;
    const ctrl = mods & (M.left_ctrl | M.right_ctrl) != 0;
    const shift = mods & (M.left_shift | M.right_shift) != 0;
    const alt = mods & (M.left_alt | M.right_alt) != 0;
    // Alt+Left, Alt+Right: the history:
    if (alt and code == 0xE04B) {
        goBack();
        return true;
    }
    if (alt and code == 0xE04D) {
        goForward();
        return true;
    }
    if (code == 0x3F) { // F5
        reload();
        return true;
    }
    if (w.on_side and w.ui.focus == null) return sideKeys(code, mods);
    if (!w.connected()) return false;
    const n = w.entries.items.len;
    const unit: usize = if (icons()) perRow() else 1;
    const cur = w.cursor;
    const move = struct {
        fn to(k: usize, sh: bool, ct: bool) void {
            if (w.entries.items.len == 0) return;
            const i = @min(k, w.entries.items.len - 1);
            w.ui.cues = true;
            if (ct and !sh) {
                w.cursor = i;
                scrollTo(i);
                return;
            }
            clickSelect(i, false, sh);
        }
    }.to;
    switch (code) {
        0xE048 => move(if (cur) |c| c -| unit else 0, shift, ctrl),
        0xE050 => move(if (cur) |c| c + unit else 0, shift, ctrl),
        0xE04B => if (icons()) move(if (cur) |c| c -| 1 else 0, shift, ctrl) else return true,
        0xE04D => if (icons()) move(if (cur) |c| c + 1 else 0, shift, ctrl) else return true,
        0xE047 => move(0, shift, ctrl),
        0xE04F => move(n, shift, ctrl),
        0xE049 => move(if (cur) |c| c -| visibleRows() * unit else 0, shift, ctrl), // Page Up
        0xE051 => move(if (cur) |c| c + visibleRows() * unit else 0, shift, ctrl), // Page Down
        0x39 => if (ctrl) if (cur) |c| {
            w.entries.items[c].selected = !w.entries.items[c].selected;
            countStatus();
        },
        0x1C, 0xE01C => if (alt) run(Cmd.properties) else if (cur) |c| openEntry(c),
        0x0E => up(),
        0xE053 => run(Cmd.delete),
        0x3C => run(Cmd.rename),
        0xE05D => contextMenu(cur, @divFloor(w.win.surface.width, 2), @divFloor(w.win.surface.height, 2)),
        else => {
            if (!ctrl) return false;
            switch (zdos.win32.virtualKey(@truncate(code))) {
                'A' => run(Cmd.select_all),
                'C' => run(Cmd.copy_path),
                'V' => run(Cmd.paste),
                'N' => if (shift) run(Cmd.new_folder),
                'L' => {
                    w.ui.setFocus(w.f_path);
                    w.ui.get(w.f_path).selectAll();
                },
                else => return false,
            }
        },
    }
    paint();
    return true;
}
