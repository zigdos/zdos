// DOCZ [FILE]: documents (.docx, .txt)
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const docx = @import("office/docx.zig");
const screen = @import("office/screen.zig");
const ui = @import("office/ui.zig");
const text = @import("office/text.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 6, 2, 0 };

const gpa = zdos.allocator;
const K = ui.K;
const Color = screen.Color;
const Atom = docx.Atom;
const Para = docx.Para;

// SETTINGS

const status_ttl_ms = 4000;
const max_undo = 300;
const tab_width = 4;

// COLOURS

const page_bg: Color = .black;
const plain_fg: Color = .light_gray;
const bold_fg: Color = .white;
const italic_fg: Color = .light_green;
const bold_italic_fg: Color = .light_cyan;
const under_fg: Color = .cyan;
const strike_fg: Color = .dark_gray;
const object_fg: Color = .light_magenta;
const marker_fg: Color = .light_green;
const border_fg: Color = .cyan;
const sel_fg: Color = .black;
const sel_bg: Color = .light_gray;
const bar_fg: Color = .black;
const bar_bg: Color = .cyan;

fn headingFg(kind: docx.StyleKind, level: u8) ?Color {
    return switch (kind) {
        .title => .light_magenta,
        .heading => switch (level) {
            1 => .light_red,
            2 => .yellow,
            else => .light_green,
        },
        .normal => null,
    };
}

// DOCUMENT AND FILE

var doc: *docx.Doc = undefined;
// The bytes the document was read from:
var source: ?[]u8 = null;
var path_buf: [512]u8 = undefined;
var path: ?[]const u8 = null;
// Saved as plain text:
var as_text = false;
var dirty = false;

// A cursor position: paragraph, atom index in it
const Pos = struct {
    p: usize = 0,
    a: usize = 0,

    fn before(x: Pos, y: Pos) bool {
        return x.p < y.p or (x.p == y.p and x.a < y.a);
    }

    fn eql(x: Pos, y: Pos) bool {
        return x.p == y.p and x.a == y.a;
    }
};

var cur: Pos = .{};
var anchor: ?Pos = null;
// Up and down keep to this column:
var want_x: ?u32 = null;
var top: usize = 0;
var quit = false;

var status: [256]u8 = undefined;
var status_len: usize = 0;
var status_time: u64 = 0;

fn setStatus(comptime fmt: []const u8, args: anytype) void {
    const s = std.fmt.bufPrint(&status, fmt, args) catch status[0..];
    status_len = s.len;
    status_time = zdos.millis();
}

fn paras() []Para {
    return doc.paras.items;
}

fn atoms(p: usize) []Atom {
    return doc.paras.items[p].atoms.items;
}

// LAYOUT: the document as screen lines, each holding fragments
// of paragraphs (several in a table row) and decorations

const Frag = struct { para: u32, from: u32, to: u32, line: u32, x: u16 };
const Deco = struct { x: u16, start: u32, len: u16, fg: Color };
const Line = struct { f0: u32 = 0, fn_: u32 = 0, d0: u32 = 0, dn: u32 = 0 };

const Sink = struct {
    lines: std.ArrayListUnmanaged(Line) = .{},
    frags: std.ArrayListUnmanaged(Frag) = .{},
    decos: std.ArrayListUnmanaged(Deco) = .{},
    chars: std.ArrayListUnmanaged(u8) = .{},

    fn reset(s: *Sink) void {
        s.lines.clearRetainingCapacity();
        s.frags.clearRetainingCapacity();
        s.decos.clearRetainingCapacity();
        s.chars.clearRetainingCapacity();
    }

    fn newLine(s: *Sink) !void {
        try s.lines.append(gpa, .{ .f0 = @intCast(s.frags.items.len), .d0 = @intCast(s.decos.items.len) });
    }

    fn last(s: *Sink) *Line {
        return &s.lines.items[s.lines.items.len - 1];
    }

    fn frag(s: *Sink, para: usize, from: usize, to: usize, x: u32) !void {
        try s.frags.append(gpa, .{ .para = @intCast(para), .from = @intCast(from), .to = @intCast(to), .line = @intCast(s.lines.items.len - 1), .x = @intCast(x) });
        s.last().fn_ += 1;
    }

    fn deco(s: *Sink, x: u32, str: []const u8, fg: Color) !void {
        try s.decos.append(gpa, .{ .x = @intCast(x), .start = @intCast(s.chars.items.len), .len = @intCast(str.len), .fg = fg });
        try s.chars.appendSlice(gpa, str);
        s.last().dn += 1;
    }

    fn repeat(s: *Sink, x: u32, cp: u21, n: usize, fg: Color) !void {
        const start = s.chars.items.len;
        var b: [4]u8 = undefined;
        const e = text.encode(cp, &b);
        for (0..n) |_| try s.chars.appendSlice(gpa, e);
        try s.decos.append(gpa, .{ .x = @intCast(x), .start = @intCast(start), .len = @intCast(s.chars.items.len - start), .fg = fg });
        s.last().dn += 1;
    }
};

var view: Sink = .{};
// A sink per table cell, reused:
var cell_sinks: std.ArrayListUnmanaged(Sink) = .{};
// Fragments by paragraph: order[para_at[p] .. para_at[p + 1]]
var order: std.ArrayListUnmanaged(u32) = .{};
var para_at: std.ArrayListUnmanaged(u32) = .{};
// The page each paragraph starts on (0-based) and the count:
var para_page: std.ArrayListUnmanaged(u32) = .{};
var pages: u32 = 1;

fn atomWidth(a: Atom, x: u32, text_x: u32) u32 {
    return switch (a.c) {
        docx.c_hidden, '\n', docx.c_page => 0,
        '\t' => tab_width - ((x -| text_x) % tab_width),
        docx.c_object => @intCast(@max(text.width(doc.objects.items[a.obj].label), 1)),
        else => 1,
    };
}

fn isSpace(a: Atom) bool {
    return a.c == ' ' or a.c == '\t';
}

// A paragraph into sink at x0, width columns; marker before it
fn layoutPara(s: *Sink, pi: usize, x0: u32, width_in: u32, marker: ?[]const u8) !void {
    const as = atoms(pi);
    const width = @max(width_in, 4);
    const end = x0 + width;
    var text_x = x0;
    try s.newLine();
    if (marker) |m| {
        const mw: u32 = @intCast(text.width(m));
        if (mw + 1 < width / 2) {
            try s.deco(x0, m, marker_fg);
            text_x = x0 + mw + 1;
        }
    }
    var x = text_x;
    var from: usize = 0;
    var i: usize = 0;
    while (i < as.len) {
        const a = as[i];
        if (a.c == docx.c_page) {
            if (i > from) {
                try s.frag(pi, from, i, text_x);
                try s.newLine();
            }
            try s.frag(pi, i, i + 1, text_x);
            try s.newLine();
            from = i + 1;
            x = text_x;
            i += 1;
            continue;
        }
        if (a.c == '\n') {
            try s.frag(pi, from, i + 1, text_x);
            try s.newLine();
            from = i + 1;
            x = text_x;
            i += 1;
            continue;
        }
        // A word up to a space, or an object alone:
        var j = i;
        var ww: u32 = 0;
        while (j < as.len) {
            const b = as[j];
            if (isSpace(b) or b.c == '\n' or b.c == docx.c_page) break;
            if (b.c == docx.c_object and j > i) break;
            ww += atomWidth(b, x + ww, text_x);
            j += 1;
            if (b.c == docx.c_object) break;
        }
        if (j == i) {
            // Spaces may hang over the end:
            x += atomWidth(a, x, text_x);
            i += 1;
            continue;
        }
        if (x + ww > end and x > text_x) {
            try s.frag(pi, from, i, text_x);
            try s.newLine();
            from = i;
            x = text_x;
        }
        if (x + ww > end) {
            // Longer than the line, cut where it ends:
            var k = i;
            while (k < j) : (k += 1) {
                const w = atomWidth(as[k], x, text_x);
                if (x + w > end and x > text_x) {
                    try s.frag(pi, from, k, text_x);
                    try s.newLine();
                    from = k;
                    x = text_x;
                }
                x += w;
            }
        } else x += ww;
        i = j;
    }
    try s.frag(pi, from, as.len, text_x);
}

fn layoutTable(t: u32, first: usize, width: u32) !usize {
    const tab = doc.tables.items[t - 1];
    var ncols: usize = tab.grid.len;
    for (tab.rows) |r| {
        var n: usize = 0;
        for (r.cells) |c| n += c.span;
        ncols = @max(ncols, n);
    }
    ncols = @max(ncols, 1);
    // Column widths after the grid's, borders between:
    const widths = try gpa.alloc(u32, ncols);
    defer gpa.free(widths);
    const inner: u32 = width -| @as(u32, @intCast(ncols + 1));
    var total: u64 = 0;
    for (0..ncols) |i| total += if (i < tab.grid.len and tab.grid[i] > 0) tab.grid[i] else 1000;
    for (0..ncols) |i| {
        const g: u64 = if (i < tab.grid.len and tab.grid[i] > 0) tab.grid[i] else 1000;
        widths[i] = @max(2, @as(u32, @intCast(g * inner / @max(total, 1))));
    }
    const col_x = try gpa.alloc(u32, ncols + 1);
    defer gpa.free(col_x);
    col_x[0] = 0;
    for (0..ncols) |i| col_x[i + 1] = col_x[i] + widths[i] + 1;
    try borderLine(col_x, 0x250C, 0x252C, 0x2510);
    var pi = first;
    const ps = paras();
    for (tab.rows, 0..) |row, ri| {
        while (cell_sinks.items.len < row.cells.len) try cell_sinks.append(gpa, .{});
        for (cell_sinks.items) |*cs| cs.reset();
        // Each cell's paragraphs, in its column:
        var cell_x = try gpa.alloc([2]u32, row.cells.len);
        defer gpa.free(cell_x);
        var g: usize = 0;
        for (row.cells, 0..) |c, ci| {
            const g0 = @min(g, ncols - 1);
            const g1 = @min(g + c.span, ncols);
            cell_x[ci] = .{ col_x[g0] + 1, col_x[@max(g1, g0 + 1)] - col_x[g0] - 1 };
            g += c.span;
        }
        var nb = docx.Numberer.init(gpa);
        defer nb.deinit();
        while (pi < ps.len and ps[pi].table == t and ps[pi].row == ri) : (pi += 1) {
            const ci = @min(ps[pi].cell, row.cells.len -| 1);
            if (row.cells.len == 0) break;
            var mb: [64]u8 = undefined;
            const m = nb.marker(doc, &ps[pi], &mb) catch null;
            try layoutPara(&cell_sinks.items[ci], pi, cell_x[ci][0], cell_x[ci][1], m);
        }
        var h: usize = 1;
        for (cell_sinks.items[0..row.cells.len]) |cs| h = @max(h, cs.lines.items.len);
        for (0..h) |k| {
            try view.newLine();
            for (row.cells, 0..) |_, ci| {
                try view.deco(cell_x[ci][0] - 1, "\u{2502}", border_fg);
                const cs = &cell_sinks.items[ci];
                if (k >= cs.lines.items.len) continue;
                const l = cs.lines.items[k];
                for (cs.frags.items[l.f0..][0..l.fn_]) |fr| {
                    var x = fr;
                    x.line = @intCast(view.lines.items.len - 1);
                    try view.frags.append(gpa, x);
                    view.last().fn_ += 1;
                }
                for (cs.decos.items[l.d0..][0..l.dn]) |d| try view.deco(d.x, cs.chars.items[d.start..][0..d.len], d.fg);
            }
            if (row.cells.len > 0) {
                const lastc = cell_x[row.cells.len - 1];
                try view.deco(lastc[0] + lastc[1], "\u{2502}", border_fg);
            }
        }
        if (ri + 1 < tab.rows.len) try borderLine(col_x, 0x251C, 0x253C, 0x2524) else try borderLine(col_x, 0x2514, 0x2534, 0x2518);
    }
    // Paragraphs the rows didn't take (the table read badly):
    while (pi < ps.len and ps[pi].table == t) : (pi += 1) {
        try layoutPara(&view, pi, 0, width, null);
    }
    return pi;
}

fn borderLine(col_x: []const u32, left: u21, mid: u21, right: u21) !void {
    try view.newLine();
    const n = col_x.len - 1;
    for (0..n) |i| {
        try view.repeat(col_x[i], if (i == 0) left else mid, 1, border_fg);
        try view.repeat(col_x[i] + 1, 0x2500, col_x[i + 1] - col_x[i] - 1, border_fg);
    }
    try view.repeat(col_x[n], right, 1, border_fg);
}

fn layout() void {
    layoutAll() catch {
        setStatus("Out of memory", .{});
    };
}

fn layoutAll() !void {
    view.reset();
    const ps = paras();
    const width: u32 = screen.cols -| 1;
    var nb = docx.Numberer.init(gpa);
    defer nb.deinit();
    try para_page.resize(gpa, ps.len);
    var page: u32 = 0;
    for (ps, 0..) |*p, i| {
        if (p.page_before and i > 0) page += 1;
        para_page.items[i] = page;
        for (p.atoms.items) |a| {
            if (isPageBreak(a)) page += 1;
        }
    }
    pages = page + 1;
    var pi: usize = 0;
    while (pi < ps.len) {
        const p = &ps[pi];
        if (p.table != 0) {
            pi = try layoutTable(p.table, pi, width);
            try view.newLine();
            continue;
        }
        var mb: [64]u8 = undefined;
        const marker = try nb.marker(doc, p, &mb);
        const indent: u32 = if (marker != null) 2 * @as(u32, @min(p.ilvl, 8)) else 0;
        try layoutPara(&view, pi, indent, width -| indent, marker);
        const cls = doc.styleClass(p.style);
        // Titles and first-level headings underlined:
        if (cls.kind == .title or (cls.kind == .heading and cls.level == 1)) {
            var w: usize = 0;
            for (p.atoms.items) |a| w += if (a.visible()) 1 else 0;
            try view.newLine();
            try view.repeat(0, if (cls.kind == .title) 0x2550 else 0x2500, @min(@max(w, 3), width), headingFg(cls.kind, cls.level).?);
        }
        // A blank line after it, unless lists go on or it is empty:
        const next_list = pi + 1 < ps.len and ps[pi + 1].table == 0 and doc.numbering(&ps[pi + 1]) != null;
        const list = marker != null;
        if (!(list and next_list) and p.atoms.items.len > 0) try view.newLine();
        pi += 1;
    }
    // The fragments of each paragraph, in order:
    try order.resize(gpa, view.frags.items.len);
    for (order.items, 0..) |*o, i| o.* = @intCast(i);
    std.sort.pdq(u32, order.items, {}, struct {
        fn lt(_: void, x: u32, y: u32) bool {
            const fx = view.frags.items[x];
            const fy = view.frags.items[y];
            if (fx.para != fy.para) return fx.para < fy.para;
            return fx.from < fy.from or (fx.from == fy.from and x < y);
        }
    }.lt);
    try para_at.resize(gpa, ps.len + 1);
    var k: usize = 0;
    for (0..ps.len + 1) |p| {
        while (k < order.items.len and view.frags.items[order.items[k]].para < p) k += 1;
        para_at.items[p] = @intCast(k);
    }
}

fn isPageBreak(a: Atom) bool {
    if (doc.page_hints) return a.c == docx.c_hidden and doc.objects.items[a.obj].page_hint;
    return a.c == docx.c_page;
}

// The fragment holding the position:
fn fragOf(pos: Pos) ?Frag {
    if (pos.p + 1 >= para_at.items.len) return null;
    const list = order.items[para_at.items[pos.p]..para_at.items[pos.p + 1]];
    if (list.len == 0) return null;
    var best = view.frags.items[list[0]];
    for (list) |fi| {
        const f = view.frags.items[fi];
        if (f.from <= pos.a) best = f;
        if (pos.a >= f.from and pos.a < f.to) return f;
    }
    return best;
}

// Where the position is on the screen: line, column
fn place(pos: Pos) [2]u32 {
    const f = fragOf(pos) orelse return .{ 0, 0 };
    var x: u32 = f.x;
    const as = atoms(pos.p);
    var i: usize = f.from;
    while (i < pos.a and i < as.len and i < f.to) : (i += 1) x += atomWidth(as[i], x, f.x);
    return .{ f.line, x };
}

// The position in fragment f nearest column x:
fn atColumn(f: Frag, x: u32) Pos {
    const as = atoms(f.para);
    var cx: u32 = f.x;
    var i: usize = f.from;
    while (i < f.to) : (i += 1) {
        const w = atomWidth(as[i], cx, f.x);
        if (x < cx + (w + 1) / 2 or as[i].c == '\n' or as[i].c == docx.c_page) break;
        cx += w;
    }
    // The end of a wrapped line is the next line's start:
    if (i == f.to and f.to < as.len and i > f.from) i -= 1;
    return normal(.{ .p = f.para, .a = i });
}

// Past hidden atoms:
fn normal(pos: Pos) Pos {
    var p = pos;
    if (p.p >= paras().len) p.p = paras().len - 1;
    const as = atoms(p.p);
    if (p.a > as.len) p.a = as.len;
    while (p.a < as.len and !as[p.a].visible()) p.a += 1;
    return p;
}

// DRAWING

fn textRows() u32 {
    return screen.rows -| 2;
}

fn selection() ?[2]Pos {
    const an = anchor orelse return null;
    if (an.eql(cur)) return null;
    return if (an.before(cur)) .{ an, cur } else .{ cur, an };
}

fn atomColors(p: *const Para, a: Atom, cls: anytype) [2]Color {
    if (a.c == docx.c_object) return .{ object_fg, page_bg };
    const fl = doc.shown(p, a);
    if (headingFg(cls.kind, cls.level)) |h| return .{ h, page_bg };
    var fg = plain_fg;
    if (fl.s == .on) fg = strike_fg;
    if (fl.u == .on) fg = under_fg;
    if (fl.i == .on) fg = italic_fg;
    if (fl.b == .on) fg = if (fl.i == .on) bold_italic_fg else bold_fg;
    return .{ fg, page_bg };
}

fn drawLine(li: usize, y: u32, sel: ?[2]Pos) void {
    const l = view.lines.items[li];
    for (view.decos.items[l.d0..][0..l.dn]) |d| {
        _ = screen.text(d.x, y, view.chars.items[d.start..][0..d.len], @intCast(text.width(view.chars.items[d.start..][0..d.len])), d.fg, page_bg);
    }
    for (view.frags.items[l.f0..][0..l.fn_]) |f| {
        const p = &paras()[f.para];
        const cls = doc.styleClass(p.style);
        const as = p.atoms.items;
        var x: u32 = f.x;
        var i: usize = f.from;
        while (i < f.to) : (i += 1) {
            const a = as[i];
            var colors = atomColors(p, a, cls);
            if (sel) |s| {
                const here: Pos = .{ .p = f.para, .a = i };
                if (!here.before(s[0]) and here.before(s[1])) colors = .{ sel_fg, sel_bg };
            }
            switch (a.c) {
                docx.c_hidden, '\n' => {},
                docx.c_page => {
                    const label = " page break ";
                    const w = screen.cols -| 1;
                    screen.fill(0, y, w, 1, 0x2500, .dark_gray, page_bg);
                    _ = screen.text((w -| @as(u32, label.len)) / 2, y, label, label.len, .dark_gray, page_bg);
                },
                '\t' => screen.fill(x, y, atomWidth(a, x, f.x), 1, ' ', colors[0], colors[1]),
                docx.c_object => {
                    const lab = doc.objects.items[a.obj].label;
                    _ = screen.text(x, y, lab, @intCast(text.width(lab)), colors[0], colors[1]);
                },
                else => screen.put(x, y, a.c, colors[0], colors[1]),
            }
            x += atomWidth(a, x, f.x);
        }
    }
}

fn pageOf(pos: Pos) u32 {
    var page = para_page.items[pos.p];
    for (atoms(pos.p)[0..@min(pos.a, atoms(pos.p).len)]) |a| {
        if (isPageBreak(a)) page += 1;
    }
    return page + 1;
}

fn draw() void {
    screen.clear(plain_fg, page_bg);
    const rows = textRows();
    const sel = selection();
    var y: u32 = 0;
    while (y < rows) : (y += 1) {
        const li = top + y;
        if (li >= view.lines.items.len) break;
        drawLine(li, y, sel);
    }
    // The status bar:
    const by = screen.rows -| 2;
    screen.fill(0, by, screen.cols, 1, ' ', bar_fg, bar_bg);
    const name = if (path) |p| ui.baseName(p) else "Untitled";
    const p = &paras()[cur.p];
    const cls = doc.styleClass(p.style);
    var style_buf: [64]u8 = undefined;
    const style_name: []const u8 = if (doc.numbering(p) != null and cls.kind == .normal) "List" else switch (cls.kind) {
        .title => "Title",
        .heading => std.fmt.bufPrint(&style_buf, "Heading {d}", .{cls.level}) catch "Heading",
        .normal => text.cut(doc.styleName(p.style), 20),
    };
    var lb: [200]u8 = undefined;
    const left = std.fmt.bufPrint(&lb, " {s}{s} | Page {d}/{d} | Paragraph {d}/{d} | {s}{s}", .{
        text.cut(name, 30),
        if (dirty) " *" else "",
        pageOf(cur),
        pages,
        cur.p + 1,
        paras().len,
        style_name,
        if (p.table != 0) " | Table" else "",
    }) catch lb[0..0];
    _ = screen.text(0, by, left, screen.cols, bar_fg, bar_bg);
    const right = "F1 Help  F10 Menu ";
    if (left.len + right.len < screen.cols) _ = screen.text(screen.cols - @as(u32, @intCast(right.len)), by, right, @intCast(right.len), bar_fg, bar_bg);
    // The message line:
    const my = screen.rows -| 1;
    screen.fill(0, my, screen.cols, 1, ' ', .light_gray, .black);
    if (status_len > 0 and zdos.millis() -% status_time < status_ttl_ms) {
        _ = screen.text(0, my, status[0..status_len], screen.cols -| 1, .light_gray, .black);
    }
}

fn redrawAll() void {
    draw();
}

fn scroll() void {
    const pl = place(cur);
    const rows = textRows();
    if (pl[0] < top) top = pl[0];
    if (rows > 0 and pl[0] >= top + rows) top = pl[0] + 1 - rows;
}

fn refresh() void {
    _ = screen.resize();
    scroll();
    draw();
    const pl = place(cur);
    const y = pl[0] -| @as(u32, @intCast(top));
    screen.flush(.{ @min(pl[1], screen.cols -| 2), y });
}

// UNDO: a step keeps the paragraphs it replaced

const Step = struct {
    from: usize,
    old: []Para,
    new_n: usize,
    cur: Pos,
    typing: bool = false,
};

var undo_steps: std.ArrayListUnmanaged(Step) = .{};
var redo_steps: std.ArrayListUnmanaged(Step) = .{};
var pending: ?Step = null;
var typing_para: ?usize = null;

fn copyPara(p: *const Para) !Para {
    var c = p.*;
    c.atoms = .{};
    try c.atoms.appendSlice(gpa, p.atoms.items);
    return c;
}

fn freeStep(s: *Step) void {
    for (s.old) |*p| p.atoms.deinit(gpa);
    gpa.free(s.old);
}

fn clearSteps(list: *std.ArrayListUnmanaged(Step)) void {
    for (list.items) |*s| freeStep(s);
    list.clearRetainingCapacity();
}

// Paragraphs [from, to) are about to change
fn begin(from: usize, to: usize) !void {
    const old = try gpa.alloc(Para, to - from);
    var n: usize = 0;
    errdefer {
        for (old[0..n]) |*p| p.atoms.deinit(gpa);
        gpa.free(old);
    }
    while (n < old.len) : (n += 1) old[n] = try copyPara(&paras()[from + n]);
    pending = .{ .from = from, .old = old, .new_n = to - from, .cur = cur };
}

// They are new_n paragraphs now
fn commit(new_n: usize) void {
    var s = pending orelse return;
    pending = null;
    s.new_n = new_n;
    if (undo_steps.items.len >= max_undo) {
        freeStep(&undo_steps.items[0]);
        _ = undo_steps.orderedRemove(0);
    }
    undo_steps.append(gpa, s) catch {
        freeStep(&s);
        return;
    };
    clearSteps(&redo_steps);
    dirty = true;
    typing_para = null;
}

// The step undone (or redone); its opposite goes to other
fn swapStep(from_list: *std.ArrayListUnmanaged(Step), to_list: *std.ArrayListUnmanaged(Step)) void {
    const s = from_list.pop() orelse return;
    const ps = &doc.paras;
    // The paragraphs there now are the opposite step's:
    const now = gpa.alloc(Para, s.new_n) catch {
        from_list.append(gpa, s) catch {};
        return;
    };
    @memcpy(now, ps.items[s.from..][0..s.new_n]);
    ps.replaceRange(gpa, s.from, s.new_n, s.old) catch {
        gpa.free(now);
        from_list.append(gpa, s) catch {};
        return;
    };
    gpa.free(s.old);
    const back: Step = .{ .from = s.from, .old = now, .new_n = s.old.len, .cur = cur };
    to_list.append(gpa, back) catch {
        var b = back;
        freeStep(&b);
    };
    cur = normal(s.cur);
    anchor = null;
    dirty = true;
    typing_para = null;
    layout();
}

// EDITING

fn fmtAt(pos: Pos) u16 {
    const as = atoms(pos.p);
    var i = pos.a;
    while (i > 0) {
        i -= 1;
        if (as[i].c != docx.c_object and as[i].c != docx.c_hidden and as[i].c != docx.c_page) return as[i].fmt;
    }
    for (as[pos.a..]) |a| {
        if (a.c != docx.c_object and a.c != docx.c_hidden and a.c != docx.c_page) return a.fmt;
    }
    return 0;
}

fn typeChar(c: u21) !void {
    if (selection() != null) try deleteSelection();
    var b: [4]u8 = undefined;
    const s = text.encode(c, &b);
    const word_go_on = typing_para == cur.p and c != ' ' and undo_steps.items.len > 0;
    if (!word_go_on) try begin(cur.p, cur.p + 1);
    try doc.insertText(cur.p, cur.a, s, fmtAt(cur));
    cur.a += 1;
    if (!word_go_on) commit(1);
    typing_para = cur.p;
    dirty = true;
    layout();
}

fn insertAtom(c: u21) !void {
    if (selection() != null) try deleteSelection();
    try begin(cur.p, cur.p + 1);
    try doc.insertAtoms(cur.p, cur.a, &.{.{ .c = c, .fmt = fmtAt(cur), .wrap = if (cur.a > 0) atoms(cur.p)[cur.a - 1].wrap else 0 }});
    cur.a += 1;
    commit(1);
    layout();
}

fn enter() !void {
    if (selection() != null) try deleteSelection();
    // Enter in an empty list item ends the list:
    const p = &paras()[cur.p];
    if (prevVisible(.{ .p = cur.p, .a = p.len() }) == null and p.table == 0 and doc.numbering(p) != null) {
        try begin(cur.p, cur.p + 1);
        try doc.setStyle(cur.p, .normal);
        commit(1);
        layout();
        return;
    }
    try begin(cur.p, cur.p + 1);
    try doc.splitPara(cur.p, cur.a);
    commit(2);
    cur = normal(.{ .p = cur.p + 1, .a = 0 });
    layout();
}

fn prevVisible(pos: Pos) ?usize {
    const as = atoms(pos.p);
    var i = pos.a;
    while (i > 0) {
        i -= 1;
        if (as[i].visible()) return i;
    }
    return null;
}

fn backspace() !void {
    if (selection() != null) return deleteSelection();
    if (prevVisible(cur)) |k| {
        try begin(cur.p, cur.p + 1);
        doc.deleteRange(cur.p, k, k + 1);
        commit(1);
        cur = normal(.{ .p = cur.p, .a = k });
    } else if (cur.p > 0 and doc.canJoin(cur.p - 1)) {
        const n = atoms(cur.p - 1).len;
        try begin(cur.p - 1, cur.p + 1);
        try doc.joinNext(cur.p - 1);
        commit(1);
        cur = normal(.{ .p = cur.p - 1, .a = n });
    }
    layout();
}

fn deleteKey() !void {
    if (selection() != null) return deleteSelection();
    const as = atoms(cur.p);
    var k = cur.a;
    while (k < as.len and !as[k].visible()) k += 1;
    if (k < as.len) {
        try begin(cur.p, cur.p + 1);
        doc.deleteRange(cur.p, k, k + 1);
        commit(1);
    } else if (doc.canJoin(cur.p)) {
        try begin(cur.p, cur.p + 2);
        try doc.joinNext(cur.p);
        commit(1);
    }
    cur = normal(cur);
    layout();
}

fn sameContainer(from: usize, to: usize) bool {
    const c = paras()[from].container;
    for (paras()[from .. to + 1]) |p| {
        if (p.container != c) return false;
    }
    return true;
}

fn deleteSelection() !void {
    const s = selection() orelse return;
    anchor = null;
    const a = s[0];
    const b = s[1];
    if (a.p == b.p) {
        try begin(a.p, a.p + 1);
        doc.deleteRange(a.p, a.a, b.a);
        commit(1);
    } else if (sameContainer(a.p, b.p)) {
        try begin(a.p, b.p + 1);
        doc.deleteRange(b.p, 0, b.a);
        for (a.p + 1..b.p) |m| doc.deleteRange(m, 0, atoms(m).len);
        doc.deleteRange(a.p, a.a, atoms(a.p).len);
        for (0..b.p - a.p) |_| try doc.joinNext(a.p);
        commit(1);
    } else {
        // Across table cells the text goes, the cells stay:
        try begin(a.p, b.p + 1);
        doc.deleteRange(b.p, 0, b.a);
        for (a.p + 1..b.p) |m| doc.deleteRange(m, 0, atoms(m).len);
        doc.deleteRange(a.p, a.a, atoms(a.p).len);
        commit(b.p - a.p + 1);
    }
    cur = normal(a);
    layout();
}

fn toggle(which: docx.Toggle) !void {
    const s = selection() orelse {
        setStatus("Select some text first (Shift and the arrow keys)", .{});
        return;
    };
    var all = true;
    var any = false;
    for (s[0].p..s[1].p + 1) |pi| {
        const from = if (pi == s[0].p) s[0].a else 0;
        const to = if (pi == s[1].p) s[1].a else atoms(pi).len;
        if (from >= to) continue;
        any = true;
        if (!doc.allOn(pi, from, to, which)) all = false;
    }
    if (!any) return;
    try begin(s[0].p, s[1].p + 1);
    for (s[0].p..s[1].p + 1) |pi| {
        const from = if (pi == s[0].p) s[0].a else 0;
        const to = if (pi == s[1].p) s[1].a else atoms(pi).len;
        if (from < to) try doc.setFlag(pi, from, to, which, !all);
    }
    commit(s[1].p - s[0].p + 1);
    layout();
}

const style_names = [_][]const u8{ "Normal", "Title", "Heading 1", "Heading 2", "Heading 3", "Bullet list", "Numbered list" };

fn chooseStyle() !void {
    const pick = ui.choose("Paragraph style", &style_names, 0) orelse return;
    const which: docx.SetStyle = @enumFromInt(pick);
    const s = selection() orelse [2]Pos{ cur, cur };
    try begin(s[0].p, s[1].p + 1);
    for (s[0].p..s[1].p + 1) |pi| try doc.setStyle(pi, which);
    commit(s[1].p - s[0].p + 1);
    setStatus("{s}", .{style_names[pick]});
    layout();
}

// CLIPBOARD: the program's own (formats kept), and the window
// server's as text

var clip: std.ArrayListUnmanaged(std.ArrayListUnmanaged(Atom)) = .{};
var clip_text: std.ArrayListUnmanaged(u8) = .{};

fn copySelection(cut: bool) !void {
    const s = selection() orelse {
        setStatus("Select some text first (Shift and the arrow keys)", .{});
        return;
    };
    for (clip.items) |*l| l.deinit(gpa);
    clip.clearRetainingCapacity();
    clip_text.clearRetainingCapacity();
    for (s[0].p..s[1].p + 1) |pi| {
        const from = if (pi == s[0].p) s[0].a else 0;
        const to = if (pi == s[1].p) s[1].a else atoms(pi).len;
        var l: std.ArrayListUnmanaged(Atom) = .{};
        for (atoms(pi)[from..to]) |a| {
            var b: [4]u8 = undefined;
            try clip_text.appendSlice(gpa, doc.atomText(a, &b));
            // Objects stay where they are (their ids are unique):
            if (a.c == docx.c_object or a.c == docx.c_hidden) continue;
            var x = a;
            x.wrap = 0;
            try l.append(gpa, x);
        }
        try clip.append(gpa, l);
        if (pi != s[1].p) try clip_text.appendSlice(gpa, "\r\n");
    }
    ui.clipSet(clip_text.items);
    if (cut) try deleteSelection();
    setStatus("{s} {d} characters", .{ if (cut) "Cut" else "Copied", clip_text.items.len });
}

fn paste() !void {
    // The window server's text, unless it is the program's own:
    var parts = std.ArrayList([]const Atom).init(gpa);
    defer parts.deinit();
    var made = std.ArrayList(Atom).init(gpa);
    defer made.deinit();
    const outside = ui.clipGet(gpa);
    defer if (outside) |o| gpa.free(o);
    if (outside != null and !std.mem.eql(u8, outside.?, clip_text.items)) {
        var spans = std.ArrayList([2]usize).init(gpa);
        defer spans.deinit();
        const fmt = fmtAt(cur);
        var it = std.mem.splitScalar(u8, outside.?, '\n');
        while (it.next()) |line_raw| {
            const line = std.mem.trimRight(u8, line_raw, "\r");
            const start = made.items.len;
            var i: usize = 0;
            while (i < line.len) {
                const g = text.glyphAt(line, i);
                i += g.len;
                try made.append(.{ .c = if (g.cp < 0x20 and g.cp != '\t') ' ' else g.cp, .fmt = fmt });
            }
            try spans.append(.{ start, made.items.len });
        }
        for (spans.items) |sp| try parts.append(made.items[sp[0]..sp[1]]);
    } else {
        for (clip.items) |l| try parts.append(l.items);
    }
    if (parts.items.len == 0) return;
    if (selection() != null) try deleteSelection();
    const n = parts.items.len;
    try begin(cur.p, cur.p + 1);
    try doc.insertAtoms(cur.p, cur.a, parts.items[0]);
    cur.a += parts.items[0].len;
    for (parts.items[1..]) |part| {
        try doc.splitPara(cur.p, cur.a);
        cur = .{ .p = cur.p + 1, .a = 0 };
        try doc.insertAtoms(cur.p, 0, part);
        cur.a = part.len;
    }
    commit(n);
    cur = normal(cur);
    layout();
}

// MOVING

fn moveLeft() void {
    if (prevVisible(cur)) |k| {
        cur.a = k;
    } else if (cur.p > 0) {
        // the paragraph before first (cur is written as it's built):
        const p = cur.p - 1;
        cur = .{ .p = p, .a = atoms(p).len };
    }
}

fn moveRight() void {
    const as = atoms(cur.p);
    if (cur.a < as.len) {
        cur = normal(.{ .p = cur.p, .a = cur.a + 1 });
    } else if (cur.p + 1 < paras().len) {
        cur = normal(.{ .p = cur.p + 1, .a = 0 });
    }
}

fn isWordChar(a: Atom) bool {
    return a.c != ' ' and a.c != '\t' and a.c != '\n' and a.c != docx.c_page;
}

fn wordLeft() void {
    if (cur.a == 0) return moveLeft();
    const as = atoms(cur.p);
    var i = cur.a;
    while (i > 0 and !isWordChar(as[i - 1])) i -= 1;
    while (i > 0 and isWordChar(as[i - 1])) i -= 1;
    cur.a = i;
}

fn wordRight() void {
    const as = atoms(cur.p);
    if (cur.a >= as.len) return moveRight();
    var i = cur.a;
    while (i < as.len and isWordChar(as[i])) i += 1;
    while (i < as.len and !isWordChar(as[i])) i += 1;
    cur = normal(.{ .p = cur.p, .a = i });
}

// Lines up (negative) or down:
fn moveLines(n: i64) void {
    const pl = place(cur);
    const x = want_x orelse pl[1];
    var line: i64 = pl[0];
    const count: i64 = @intCast(view.lines.items.len);
    var left = n;
    var best: ?Frag = null;
    while (left != 0) {
        const step: i64 = if (left > 0) 1 else -1;
        var l = line + step;
        // Lines without text (borders, blanks) are passed:
        while (l >= 0 and l < count and view.lines.items[@intCast(l)].fn_ == 0) l += step;
        if (l < 0 or l >= count) break;
        line = l;
        left -= step;
        const li = view.lines.items[@intCast(l)];
        var bd: u32 = std.math.maxInt(u32);
        for (view.frags.items[li.f0..][0..li.fn_]) |f| {
            const w = fragWidth(f);
            const d: u32 = if (x < f.x) f.x - x else if (x > f.x + w) x - f.x - w else 0;
            if (d < bd) {
                bd = d;
                best = f;
            }
        }
    }
    if (best) |f| cur = atColumn(f, x);
    want_x = x;
}

fn fragWidth(f: Frag) u32 {
    const as = atoms(f.para);
    var x: u32 = f.x;
    for (as[f.from..f.to]) |a| x += atomWidth(a, x, f.x);
    return x - f.x;
}

fn lineHome(to_end: bool) void {
    const f = fragOf(cur) orelse return;
    if (!to_end) {
        cur.a = f.from;
        return;
    }
    var e = f.to;
    // A wrapped line ends before its last space:
    if (e < atoms(cur.p).len and e > f.from) e -= 1;
    cur.a = e;
}

// FINDING

var find_line: ui.Line = .{};
var find_text: [256]u8 = undefined;
var find_len: usize = 0;

fn find(ask_text: bool) void {
    if (ask_text or find_len == 0) {
        const q = ui.prompt("Find: ", find_text[0..find_len]) orelse return;
        if (q.len == 0) return;
        find_len = @min(q.len, find_text.len);
        @memcpy(find_text[0..find_len], q[0..find_len]);
    }
    const needle = find_text[0..find_len];
    var buf = std.ArrayList(u8).init(gpa);
    defer buf.deinit();
    var map = std.ArrayList(u32).init(gpa);
    defer map.deinit();
    const n = paras().len;
    for (0..n + 1) |k| {
        const pi = (cur.p + k) % n;
        buf.clearRetainingCapacity();
        map.clearRetainingCapacity();
        // The paragraph's text, each byte's atom:
        for (atoms(pi), 0..) |a, ai| {
            var b: [4]u8 = undefined;
            const s = doc.atomText(a, &b);
            buf.appendSlice(s) catch return;
            for (s) |_| map.append(@intCast(ai)) catch return;
        }
        map.append(@intCast(atoms(pi).len)) catch return;
        var start: usize = 0;
        if (k == 0) {
            // After the cursor:
            while (start < map.items.len - 1 and map.items[start] <= cur.a) start += 1;
            if (anchor == null and cur.a == 0) start = 0;
        }
        if (text.indexOfIgnoreCase(buf.items[start..], needle)) |at| {
            const from = map.items[start + at];
            const to = map.items[start + at + needle.len];
            anchor = .{ .p = pi, .a = from };
            cur = .{ .p = pi, .a = to };
            setStatus("Found; F3 finds the next", .{});
            return;
        }
    }
    setStatus("\"{s}\" not found", .{needle});
}

// HEADINGS

fn headings() !void {
    var items = std.ArrayList([]const u8).init(gpa);
    defer {
        for (items.items) |s| gpa.free(s);
        items.deinit();
    }
    var at = std.ArrayList(usize).init(gpa);
    defer at.deinit();
    var start: usize = 0;
    for (paras(), 0..) |*p, i| {
        const cls = doc.styleClass(p.style);
        if (cls.kind == .normal or p.table != 0) continue;
        var s = std.ArrayList(u8).init(gpa);
        errdefer s.deinit();
        try s.appendNTimes(' ', 2 * @as(usize, cls.level -| 1));
        for (p.atoms.items) |a| {
            if (s.items.len > 70) break;
            var b: [4]u8 = undefined;
            if (a.visible() and a.c != docx.c_object) try s.appendSlice(doc.atomText(a, &b));
        }
        if (i <= cur.p) start = items.items.len;
        try items.append(try s.toOwnedSlice());
        try at.append(i);
    }
    if (items.items.len == 0) {
        setStatus("The document has no headings", .{});
        return;
    }
    const pick = ui.choose("Headings", items.items, start) orelse return;
    cur = normal(.{ .p = at.items[pick], .a = 0 });
    anchor = null;
    // The heading at the top:
    top = place(cur)[0];
}

// FILES

fn setPath(p: []const u8) void {
    const n = @min(p.len, path_buf.len);
    @memcpy(path_buf[0..n], p[0..n]);
    path = path_buf[0..n];
    var eb: [8]u8 = undefined;
    as_text = std.mem.eql(u8, ui.extension(&eb, path.?), ".txt");
}

fn freeDoc() void {
    doc.destroy();
    if (source) |s| gpa.free(s);
    source = null;
    clearSteps(&undo_steps);
    clearSteps(&redo_steps);
}

// A new document if the file is missing
fn openFile(p: []const u8) !void {
    var eb: [8]u8 = undefined;
    const ext = ui.extension(&eb, p);
    const bytes = ui.readFile(gpa, p) catch |e| switch (e) {
        error.NotFound => {
            doc = if (std.mem.eql(u8, ext, ".txt")) try docx.Doc.fromText(gpa, "") else try docx.Doc.new(gpa);
            setPath(p);
            setStatus("New file", .{});
            return;
        },
        else => return e,
    };
    const zip = std.mem.startsWith(u8, bytes, "PK");
    if (!zip) {
        defer gpa.free(bytes);
        doc = try docx.Doc.fromText(gpa, bytes);
    } else {
        errdefer gpa.free(bytes);
        doc = try docx.Doc.open(gpa, bytes);
        source = bytes;
    }
    setPath(p);
    if (!zip) as_text = true;
}

fn save(ask_name: bool) bool {
    if (ask_name or path == null) {
        const q = ui.prompt("Save as (.docx or .txt): ", path orelse "") orelse return false;
        if (q.len == 0) return false;
        setPath(q);
    }
    const p = path.?;
    const data = (if (as_text) doc.plainText(gpa) else doc.save(gpa)) catch |e| {
        setStatus("Can't save: {s}", .{ui.errorText(e)});
        return false;
    };
    defer gpa.free(data);
    ui.writeFile(p, data) catch |e| {
        setStatus("Can't save {s}: {s}", .{ ui.baseName(p), ui.errorText(e) });
        return false;
    };
    dirty = false;
    setStatus("Saved {s}, {d} bytes{s}", .{ ui.baseName(p), data.len, if (as_text) " as text" else "" });
    return true;
}

// False: cancelled
fn keepOrSave() bool {
    if (!dirty) return true;
    return switch (ui.ask("Unsaved changes", "Save the changes first?")) {
        .yes => save(false),
        .no => true,
        .cancel => false,
    };
}

fn newDoc() !void {
    if (!keepOrSave()) return;
    const d = try docx.Doc.new(gpa);
    freeDoc();
    doc = d;
    path = null;
    as_text = false;
    dirty = false;
    cur = .{};
    anchor = null;
    top = 0;
    layout();
}

fn openAsk() !void {
    if (!keepOrSave()) return;
    const q = ui.prompt("Open: ", "") orelse return;
    if (q.len == 0) return;
    var name_buf: [512]u8 = undefined;
    const name = name_buf[0..@min(q.len, name_buf.len)];
    @memcpy(name, q[0..name.len]);
    const old = doc;
    const old_source = source;
    source = null;
    openFile(name) catch |e| {
        doc = old;
        source = old_source;
        setStatus("Can't open {s}: {s}", .{ name, ui.errorText(e) });
        return;
    };
    old.destroy();
    if (old_source) |s| gpa.free(s);
    clearSteps(&undo_steps);
    clearSteps(&redo_steps);
    dirty = false;
    cur = normal(.{});
    anchor = null;
    top = 0;
    layout();
}

// KEYS

const help_lines = [_][]const u8{
    "Arrows, Home, End, PgUp, PgDn   move (Ctrl: by words, to the ends)",
    "Shift with a movement           select;  Ctrl+A all",
    "Enter  new paragraph    Shift+Enter  line break    Ctrl+Enter  page break",
    "Ctrl+B / I / U   bold, italic, underline the selection",
    "F2  paragraph style (Normal, Title, Heading 1-3, lists)",
    "Ctrl+C / X / V  copy, cut, paste    Ctrl+Z / Y  undo, redo",
    "Ctrl+F  find    F3  find next       Ctrl+G  go to a heading",
    "Ctrl+S  save    F12  save as (.docx, .txt)",
    "Ctrl+N  new     Ctrl+O  open        Ctrl+Q  quit     F10  menu",
    "",
    "Colours: title magenta, heading 1 red, 2 yellow, 3+ green; bold",
    "white, italic green, both cyan, underlined dark cyan, struck grey",
};

const menu_items = [_]struct { []const u8, u32 }{
    .{ "Save                Ctrl+S", ui.ctrl('s') },
    .{ "Save as...          F12", ui.f(12) },
    .{ "New                 Ctrl+N", ui.ctrl('n') },
    .{ "Open...             Ctrl+O", ui.ctrl('o') },
    .{ "Find...             Ctrl+F", ui.ctrl('f') },
    .{ "Find next           F3", ui.f(3) },
    .{ "Go to heading...    Ctrl+G", ui.ctrl('g') },
    .{ "Paragraph style...  F2", ui.f(2) },
    .{ "Bold                Ctrl+B", ui.ctrl('b') },
    .{ "Italic              Ctrl+I", ui.ctrl('i') },
    .{ "Underline           Ctrl+U", ui.ctrl('u') },
    .{ "Line break          Shift+Enter", K.enter | 0x1000_0000 },
    .{ "Page break          Ctrl+Enter", ui.ctrl('m') },
    .{ "Undo                Ctrl+Z", ui.ctrl('z') },
    .{ "Redo                Ctrl+Y", ui.ctrl('y') },
    .{ "Copy                Ctrl+C", ui.ctrl('c') },
    .{ "Cut                 Ctrl+X", ui.ctrl('x') },
    .{ "Paste               Ctrl+V", ui.ctrl('v') },
    .{ "Select all          Ctrl+A", ui.ctrl('a') },
    .{ "Help                F1", ui.f(1) },
    .{ "Quit                Ctrl+Q", ui.ctrl('q') },
};

fn menu() void {
    var names: [menu_items.len][]const u8 = undefined;
    for (menu_items, 0..) |m, i| names[i] = m[0];
    const pick = ui.choose("DOCZ", &names, 0) orelse return;
    const code = menu_items[pick][1];
    if (code == K.enter | 0x1000_0000) {
        handle(.{ .code = K.enter, .shift = true });
    } else handle(.{ .code = code });
}

fn isMove(code: u32) bool {
    return switch (code) {
        K.up, K.down, K.left, K.right, K.home, K.end, K.page_up, K.page_down => true,
        else => false,
    };
}

fn handle(k: ui.Key) void {
    handleKey(k) catch |e| {
        setStatus("{s}", .{ui.errorText(e)});
        if (pending) |*s| {
            freeStep(s);
            pending = null;
        }
        layout();
    };
}

fn handleKey(k: ui.Key) !void {
    const code = k.code;
    if (isMove(code)) {
        if (k.shift) {
            if (anchor == null) anchor = cur;
        } else anchor = null;
        if (code != K.up and code != K.down and code != K.page_up and code != K.page_down) want_x = null;
        switch (code) {
            K.left => if (k.ctrl) wordLeft() else moveLeft(),
            K.right => if (k.ctrl) wordRight() else moveRight(),
            K.up => moveLines(-1),
            K.down => moveLines(1),
            K.page_up => moveLines(-@as(i64, textRows() -| 1)),
            K.page_down => moveLines(@as(i64, textRows() -| 1)),
            K.home => if (k.ctrl) {
                cur = normal(.{});
            } else lineHome(false),
            K.end => if (k.ctrl) {
                cur = .{ .p = paras().len - 1, .a = atoms(paras().len - 1).len };
            } else lineHome(true),
            else => {},
        }
        typing_para = null;
        return;
    }
    want_x = null;
    switch (code) {
        K.esc => anchor = null,
        K.resized => {
            _ = screen.resize();
            layout();
        },
        K.enter => if (k.shift) try insertAtom('\n') else try enter(),
        K.tab => try typeChar('\t'),
        K.backspace => try backspace(),
        K.delete => try deleteKey(),
        else => {
            if (code == ui.ctrl('q')) {
                if (keepOrSave()) quit = true;
            } else if (code == ui.ctrl('s')) {
                _ = save(false);
            } else if (code == ui.f(12)) {
                _ = save(true);
            } else if (code == ui.ctrl('n')) {
                try newDoc();
            } else if (code == ui.ctrl('o')) {
                try openAsk();
            } else if (code == ui.ctrl('f')) {
                find(true);
            } else if (code == ui.f(3)) {
                find(false);
            } else if (code == ui.ctrl('g') or code == ui.f(5)) {
                try headings();
            } else if (code == ui.f(2)) {
                try chooseStyle();
            } else if (code == ui.ctrl('b')) {
                try toggle(.bold);
            } else if (code == ui.ctrl('i')) {
                try toggle(.italic);
            } else if (code == ui.ctrl('u')) {
                try toggle(.underline);
            } else if (code == ui.ctrl('m') or code == ui.ctrl('j')) {
                try insertAtom(docx.c_page);
            } else if (code == ui.ctrl('z')) {
                swapStep(&undo_steps, &redo_steps);
            } else if (code == ui.ctrl('y')) {
                swapStep(&redo_steps, &undo_steps);
            } else if (code == ui.ctrl('c')) {
                try copySelection(false);
            } else if (code == ui.ctrl('x')) {
                try copySelection(true);
            } else if (code == ui.ctrl('v')) {
                try paste();
            } else if (code == ui.ctrl('a')) {
                anchor = .{};
                cur = .{ .p = paras().len - 1, .a = atoms(paras().len - 1).len };
            } else if (code == ui.f(1)) {
                _ = ui.message("DOCZ keys", &help_lines, false);
            } else if (code == ui.f(10)) {
                menu();
            } else if (k.char()) |c| {
                if (!k.ctrl or k.alt) try typeChar(c);
            }
        },
    }
}

pub fn main(args: []const u8) u8 {
    if (zdos.outputRedirected()) {
        zdos.print("DOCZ: output is redirected, the editor needs the screen\n");
        return 1;
    }
    if (ui.argument(args)) |name| {
        openFile(name) catch |e| {
            zdos.printf("DOCZ: can't open {s}: {s}\n", .{ name, ui.errorText(e) });
            return 1;
        };
    } else {
        doc = docx.Doc.new(gpa) catch {
            zdos.print("DOCZ: out of memory\n");
            return 1;
        };
    }
    if (!screen.resize()) {
        zdos.print("DOCZ: out of memory\n");
        return 1;
    }
    screen.enter();
    ui.redraw = redrawAll;
    layout();
    cur = normal(.{});
    if (status_len == 0) setStatus("F1 help, F10 menu, Ctrl+Q quit", .{});
    while (!quit) {
        const w = screen.cols;
        refresh();
        handle(ui.read());
        // Keys already waiting (a held arrow) before drawing again:
        while (!quit) handle(ui.poll() orelse break);
        if (screen.cols != w) layout();
    }
    screen.leave();
    return 0;
}
