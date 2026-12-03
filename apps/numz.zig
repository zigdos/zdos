// NUMZ [FILE]: spreadsheets (.xlsx, .csv)
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const xlsx = @import("office/xlsx.zig");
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
const Cell = xlsx.Cell;
const formula = xlsx.formula;

// SETTINGS

const status_ttl_ms = 5000;
const max_undo = 200;
const max_width = 60;

// COLOURS

const grid_bg: Color = .black;
const text_fg: Color = .light_gray;
const line_fg: Color = .dark_gray;
const head_fg: Color = .black;
const head_bg: Color = .light_gray;
const head_cur_bg: Color = .cyan;
const cur_fg: Color = .black;
const cur_bg: Color = .cyan;
const sel_fg: Color = .black;
const sel_bg: Color = .light_gray;
const err_fg: Color = .light_red;
const kept_fg: Color = .yellow;
const tab_fg: Color = .black;
const tab_bg: Color = .light_gray;
const tab_cur_bg: Color = .white;

// THE WORKBOOK AND FILE

var wb: *xlsx.Workbook = undefined;
var path_buf: [512]u8 = undefined;
var path: ?[]const u8 = null;
var as_csv = false;
var sheet: u32 = 0;
var row: u32 = 0;
var col: u32 = 0;
var anchor: ?[2]u32 = null;
var top_row: u32 = 0;
var left_col: u32 = 0;
var quit = false;

// Editing a cell on the line above the grid:
var editing = false;
var line: ui.Line = .{};

var status: [256]u8 = undefined;
var status_len: usize = 0;
var status_time: u64 = 0;

fn setStatus(comptime fmt: []const u8, args: anytype) void {
    const s = std.fmt.bufPrint(&status, fmt, args) catch status[0..];
    status_len = s.len;
    status_time = zdos.millis();
}

fn sh() *xlsx.Sheet {
    return &wb.sheets.items[sheet];
}

fn now() f64 {
    const t = zdos.getTime();
    return xlsx.numfmt.fromClock(t.year, t.month, t.day, t.hour, t.minute, t.second);
}

fn recalc() void {
    wb.recalc(now()) catch {
        setStatus("Out of memory while calculating", .{});
        return;
    };
    if (wb.cycles > 0) if (wb.cycle_at) |c| {
        var b: [16]u8 = undefined;
        setStatus("Circular reference: {s}!{s} and {d} more cells show #REF!", .{ wb.sheets.items[c.sheet].name, formula.cellName(&b, c.row, c.col), wb.cycles - 1 });
    };
}

// Cells of the selection (or the cursor's):
const Rect = struct { r1: u32, c1: u32, r2: u32, c2: u32 };

fn selection() Rect {
    const a = anchor orelse return .{ .r1 = row, .c1 = col, .r2 = row, .c2 = col };
    return .{ .r1 = @min(a[0], row), .c1 = @min(a[1], col), .r2 = @max(a[0], row), .c2 = @max(a[1], col) };
}

fn selected(r: u32, c: u32) bool {
    if (anchor == null) return false;
    const s = selection();
    return r >= s.r1 and r <= s.r2 and c >= s.c1 and c <= s.c2;
}

// GEOMETRY

fn colChars(c: u32) u32 {
    const w = sh().colWidth(c);
    if (w <= 0) return 0;
    return @intFromFloat(std.math.clamp(@round(w), 1, max_width));
}

fn gutter() u32 {
    var b: [16]u8 = undefined;
    const last = std.fmt.bufPrint(&b, "{d}", .{top_row + screen.rows + 1}) catch "9999";
    return @intCast(@max(last.len, 3) + 1);
}

fn gridRows() u32 {
    // The edit line, the column letters; the tabs, the message line:
    return screen.rows -| 4;
}

const VisCol = struct { c: u32, x: u32, w: u32 };

// The columns shown, frozen ones first:
fn visibleCols(out: []VisCol) []VisCol {
    var n: usize = 0;
    var x = gutter();
    const frozen = sh().freeze_cols;
    var c: u32 = 0;
    while (c < frozen and n < out.len and x < screen.cols) : (c += 1) {
        const w = colChars(c);
        if (w == 0) continue;
        out[n] = .{ .c = c, .x = x, .w = w };
        n += 1;
        x += w + 1;
    }
    c = @max(left_col, frozen);
    while (n < out.len and x < screen.cols and c < formula.max_cols) : (c += 1) {
        const w = colChars(c);
        if (w == 0) continue;
        out[n] = .{ .c = c, .x = x, .w = w };
        n += 1;
        x += w + 1;
    }
    return out[0..n];
}

fn visibleRows(out: []u32) []u32 {
    var n: usize = 0;
    const frozen = sh().freeze_rows;
    var r: u32 = 0;
    while (r < frozen and n < out.len and n < gridRows()) : (r += 1) {
        out[n] = r;
        n += 1;
    }
    r = @max(top_row, frozen);
    while (n < out.len and n < gridRows() and r < formula.max_rows) : (r += 1) {
        out[n] = r;
        n += 1;
    }
    return out[0..n];
}

fn scroll() void {
    const s = sh();
    if (row >= s.freeze_rows) {
        if (row < top_row or top_row < s.freeze_rows) top_row = @max(row, s.freeze_rows);
        const room = gridRows() -| s.freeze_rows;
        if (room > 0 and row >= top_row + room) top_row = row + 1 - room;
    }
    if (col >= s.freeze_cols) {
        if (col < left_col or left_col < s.freeze_cols) left_col = @max(col, s.freeze_cols);
        // Leftmost column on until the cursor's fits:
        while (left_col < col) {
            var vb: [256]VisCol = undefined;
            const vis = visibleCols(&vb);
            var fits = false;
            for (vis) |v| {
                if (v.c == col and v.x + v.w <= screen.cols) fits = true;
            }
            if (fits) break;
            left_col += 1;
        }
    }
}

// DRAWING

fn cellColors(c: ?*const Cell, r: u32, cc: u32) [2]Color {
    if (r == row and cc == col) return .{ cur_fg, cur_bg };
    if (selected(r, cc)) return .{ sel_fg, sel_bg };
    const x = c orelse return .{ text_fg, grid_bg };
    if (x.value == .err) return .{ err_fg, grid_bg };
    if (x.keepsCached()) return .{ kept_fg, grid_bg };
    if (x.ftext != null) return .{ .white, grid_bg };
    return .{ text_fg, grid_bg };
}

fn drawCell(v: VisCol, y: u32, r: u32, vis: []const VisCol, vi: usize) void {
    const s = sh();
    const c = s.get(r, v.c);
    const colors = cellColors(c, r, v.c);
    // A merged area shows its top left cell over its width:
    var w = v.w;
    if (s.mergeAt(r, v.c)) |m| {
        if (r != m.r1 or v.c != m.c1) {
            screen.fill(v.x, y, v.w, 1, ' ', colors[0], colors[1]);
            return;
        }
        var k = vi + 1;
        while (k < vis.len and vis[k].c <= m.c2) : (k += 1) w = vis[k].x + vis[k].w - v.x;
    }
    screen.fill(v.x, y, w, 1, ' ', colors[0], colors[1]);
    const x = c orelse return;
    var buf: [128]u8 = undefined;
    const shown = wb.shown(x, &buf, w);
    var tw: u32 = @intCast(text.width(shown.text));
    // Text runs on over empty cells to its right:
    if (shown.alignment == .left and tw > w and !(r == row and v.c == col)) {
        var k = vi + 1;
        while (k < vis.len and tw > w) : (k += 1) {
            const n = s.get(r, vis[k].c);
            if ((n != null and !n.?.isEmpty()) or s.mergeAt(r, vis[k].c) != null or (r == row and vis[k].c == col) or selected(r, vis[k].c)) break;
            w = vis[k].x + vis[k].w - v.x;
        }
    }
    tw = @min(tw, w);
    const x0 = switch (shown.alignment) {
        .left => v.x,
        .right => v.x + w - tw,
        .center => v.x + (w - tw) / 2,
    };
    _ = screen.text(x0, y, shown.text, tw, colors[0], colors[1]);
}

fn draw() void {
    screen.clear(text_fg, grid_bg);
    const s = sh();
    var vb: [256]VisCol = undefined;
    const vis = visibleCols(&vb);
    var rb: [256]u32 = undefined;
    const rows = visibleRows(&rb);
    const g = gutter();
    // The edit line:
    var nb: [32]u8 = undefined;
    const name = formula.cellName(&nb, row, col);
    _ = screen.text(0, 0, name, 8, .yellow, .black);
    var edit_x: u32 = 0;
    if (editing) {
        edit_x = line.draw(9, 0, screen.cols -| 10, ui.field_look);
    } else {
        var ib: [1024]u8 = undefined;
        const in = wb.input(sheet, row, col, &ib);
        _ = screen.text(9, 0, in, screen.cols -| 10, .white, .black);
    }
    // Column letters:
    screen.fill(0, 1, screen.cols, 1, ' ', head_fg, head_bg);
    for (vis) |v| {
        var lb: [8]u8 = undefined;
        const l = formula.colName(&lb, v.c);
        const bg = if (v.c == col) head_cur_bg else head_bg;
        screen.fill(v.x, 1, v.w, 1, ' ', head_fg, bg);
        const lx = v.x + (v.w -| @as(u32, @intCast(l.len))) / 2;
        _ = screen.text(lx, 1, l, @intCast(@min(l.len, v.w)), head_fg, bg);
    }
    for (rows, 0..) |r, i| {
        const y: u32 = @intCast(2 + i);
        var b: [16]u8 = undefined;
        const num = std.fmt.bufPrint(&b, "{d}", .{r + 1}) catch "";
        const bg = if (r == row) head_cur_bg else head_bg;
        screen.fill(0, y, g - 1, 1, ' ', head_fg, bg);
        _ = screen.text(g - 1 - @as(u32, @intCast(num.len)), y, num, @intCast(num.len), head_fg, bg);
        for (vis) |v| screen.put(v.x + v.w, y, 0x2502, line_fg, grid_bg);
        // Right to left: text running over lies on top:
        var k = vis.len;
        while (k > 0) {
            k -= 1;
            drawCell(vis[k], y, r, vis, k);
        }
        // Frozen columns end with a stronger line:
        if (s.freeze_cols > 0) {
            for (vis) |v| {
                if (v.c == s.freeze_cols - 1) screen.put(v.x + v.w, y, 0x2551, .light_gray, grid_bg);
            }
        }
    }
    // Sheet tabs:
    const ty = screen.rows -| 2;
    screen.fill(0, ty, screen.cols, 1, ' ', tab_fg, tab_bg);
    var x: u32 = 0;
    for (wb.sheets.items, 0..) |t, i| {
        if (x >= screen.cols) break;
        const w: u32 = @intCast(@min(text.width(t.name) + 2, 30));
        const bg = if (i == sheet) tab_cur_bg else tab_bg;
        _ = screen.text(x, ty, " ", 1, tab_fg, bg);
        _ = screen.text(x + 1, ty, t.name, w -| 2, tab_fg, bg);
        _ = screen.text(x + w - 1, ty, " ", 1, tab_fg, bg);
        x += w + 1;
    }
    var rb2: [96]u8 = undefined;
    const right = std.fmt.bufPrint(&rb2, "{s}{s} F1 Help  F10 Menu ", .{ if (path) |p| text.cut(ui.baseName(p), 24) else "Untitled", if (wb.dirty) " *" else "" }) catch "";
    if (x + right.len < screen.cols) _ = screen.text(screen.cols - @as(u32, @intCast(right.len)), ty, right, @intCast(right.len), tab_fg, tab_bg);
    // The message line:
    const my = screen.rows -| 1;
    screen.fill(0, my, screen.cols, 1, ' ', .light_gray, .black);
    if (status_len > 0 and zdos.millis() -% status_time < status_ttl_ms) {
        _ = screen.text(0, my, status[0..status_len], screen.cols -| 1, .light_gray, .black);
    } else if (s.get(row, col)) |c| {
        if (c.keepsCached()) _ = screen.text(0, my, "This formula's value is the file's: it uses a function not calculated here", screen.cols -| 1, kept_fg, .black);
    }
    if (editing) cursor_at = .{ edit_x, 0 } else cursor_at = null;
}

var cursor_at: ?[2]u32 = null;

fn redrawAll() void {
    draw();
}

fn refresh() void {
    _ = screen.resize();
    scroll();
    draw();
    screen.flush(cursor_at);
}

// UNDO

const Edit = struct { sheet: u32, row: u32, col: u32, old: ?Cell, new: ?Cell };

const Snapshot = struct {
    sheets: []SheetState,
};

const SheetState = struct {
    cells: std.AutoHashMapUnmanaged(u64, Cell),
    rows: std.AutoHashMapUnmanaged(u32, []const u8),
    cols: std.ArrayListUnmanaged(xlsx.Col),
    merges: std.ArrayListUnmanaged(formula.Area),
    n_rows: u32,
    n_cols: u32,
    freeze_rows: u32,
    freeze_cols: u32,
};

const Step = struct {
    edits: []Edit = &.{},
    snap: ?Snapshot = null,
    row: u32,
    col: u32,
    sheet: u32,
};

var undo_steps: std.ArrayListUnmanaged(Step) = .{};
var redo_steps: std.ArrayListUnmanaged(Step) = .{};

fn freeSnapshot(s: *Snapshot) void {
    for (s.sheets) |*x| {
        x.cells.deinit(gpa);
        x.rows.deinit(gpa);
        x.cols.deinit(gpa);
        x.merges.deinit(gpa);
    }
    gpa.free(s.sheets);
}

fn freeStep(s: *Step) void {
    gpa.free(s.edits);
    if (s.snap) |*x| freeSnapshot(x);
}

fn clearSteps(list: *std.ArrayListUnmanaged(Step)) void {
    for (list.items) |*s| freeStep(s);
    list.clearRetainingCapacity();
}

fn push(s: Step) void {
    if (undo_steps.items.len >= max_undo) {
        freeStep(&undo_steps.items[0]);
        _ = undo_steps.orderedRemove(0);
    }
    undo_steps.append(gpa, s) catch {
        var x = s;
        freeStep(&x);
        return;
    };
    clearSteps(&redo_steps);
}

fn snapshot() !Snapshot {
    const states = try gpa.alloc(SheetState, wb.sheets.items.len);
    var n: usize = 0;
    errdefer {
        var s: Snapshot = .{ .sheets = states[0..n] };
        freeSnapshot(&s);
    }
    for (wb.sheets.items) |*s| {
        states[n] = .{
            .cells = try s.cells.clone(gpa),
            .rows = try s.rows.clone(gpa),
            .cols = try s.cols.clone(gpa),
            .merges = try s.merges.clone(gpa),
            .n_rows = s.n_rows,
            .n_cols = s.n_cols,
            .freeze_rows = s.freeze_rows,
            .freeze_cols = s.freeze_cols,
        };
        n += 1;
    }
    return .{ .sheets = states };
}

// The workbook as in the snapshot; the snapshot holds what was
fn swapSnapshot(snap: *Snapshot) void {
    for (wb.sheets.items, snap.sheets) |*s, *x| {
        std.mem.swap(@TypeOf(s.cells), &s.cells, &x.cells);
        std.mem.swap(@TypeOf(s.rows), &s.rows, &x.rows);
        std.mem.swap(@TypeOf(s.cols), &s.cols, &x.cols);
        std.mem.swap(@TypeOf(s.merges), &s.merges, &x.merges);
        std.mem.swap(u32, &s.n_rows, &x.n_rows);
        std.mem.swap(u32, &s.n_cols, &x.n_cols);
        std.mem.swap(u32, &s.freeze_rows, &x.freeze_rows);
        std.mem.swap(u32, &s.freeze_cols, &x.freeze_cols);
        s.modified = true;
        s.layout = true;
        // Cells written anew (their places may have moved):
        var it = s.cells.iterator();
        while (it.next()) |e| e.value_ptr.raw = null;
    }
}

fn undoRedo(from_list: *std.ArrayListUnmanaged(Step), to_list: *std.ArrayListUnmanaged(Step), back: bool) void {
    var s = from_list.pop() orelse return;
    if (s.snap) |*snap| {
        swapSnapshot(snap);
    } else {
        // Undone in reverse, redone in order:
        var i: usize = 0;
        while (i < s.edits.len) : (i += 1) {
            const e = s.edits[if (back) s.edits.len - 1 - i else i];
            wb.put(e.sheet, e.row, e.col, if (back) e.old else e.new) catch {};
        }
    }
    sheet = @min(s.sheet, @as(u32, @intCast(wb.sheets.items.len - 1)));
    row = s.row;
    col = s.col;
    anchor = null;
    wb.dirty = true;
    to_list.append(gpa, s) catch freeStep(&s);
    recalc();
}

// Edits of one step, the cells as they become:
const Batch = struct {
    edits: std.ArrayListUnmanaged(Edit) = .{},

    fn set(b: *Batch, s: u32, r: u32, c: u32, new: ?Cell) !void {
        const old = wb.cell(s, r, c);
        try b.edits.append(gpa, .{ .sheet = s, .row = r, .col = c, .old = if (old) |o| o.* else null, .new = new });
        try wb.put(s, r, c, new);
    }

    fn done(b: *Batch) void {
        if (b.edits.items.len == 0) return;
        const edits = b.edits.toOwnedSlice(gpa) catch {
            b.edits.deinit(gpa);
            return;
        };
        push(.{ .edits = edits, .row = row, .col = col, .sheet = sheet });
        recalc();
    }

    fn deinit(b: *Batch) void {
        b.edits.deinit(gpa);
    }
};

// EDITING

fn beginEdit(initial: []const u8) void {
    line.set(initial);
    editing = true;
}

// The line into the cell; false: not taken (an error shown)
fn commitEdit() !bool {
    const typed = line.slice();
    const old = wb.cell(sheet, row, col);
    const before: ?Cell = if (old) |o| o.* else null;
    if (try wb.setInput(sheet, row, col, typed)) |msg| {
        setStatus("{s}", .{msg});
        return false;
    }
    editing = false;
    const new = wb.cell(sheet, row, col);
    const edits = try gpa.alloc(Edit, 1);
    edits[0] = .{ .sheet = sheet, .row = row, .col = col, .old = before, .new = if (new) |n| n.* else null };
    push(.{ .edits = edits, .row = row, .col = col, .sheet = sheet });
    recalc();
    return true;
}

fn clearCells() !void {
    const r = selection();
    var b: Batch = .{};
    defer b.deinit();
    var rr = r.r1;
    while (rr <= r.r2) : (rr += 1) {
        var cc = r.c1;
        while (cc <= r.c2) : (cc += 1) {
            const old = wb.cell(sheet, rr, cc) orelse continue;
            if (old.isEmpty()) continue;
            try b.set(sheet, rr, cc, .{ .style = old.style });
        }
        if (rr == formula.max_rows - 1) break;
    }
    b.done();
}

// CLIPBOARD: cells as copied (formulas move when pasted), and the
// window server's text, tab separated

const Clip = struct { rows: u32 = 0, cols: u32 = 0, r0: u32 = 0, c0: u32 = 0, cells: std.ArrayListUnmanaged(?Cell) = .{} };
var clip: Clip = .{};
var clip_text: std.ArrayListUnmanaged(u8) = .{};

fn copyCells(cut: bool) !void {
    const r = selection();
    const rows = r.r2 - r.r1 + 1;
    const cols = r.c2 - r.c1 + 1;
    if (@as(u64, rows) * cols > 1_000_000) {
        setStatus("Too many cells to copy", .{});
        return;
    }
    clip.cells.clearRetainingCapacity();
    clip_text.clearRetainingCapacity();
    clip = .{ .rows = rows, .cols = cols, .r0 = r.r1, .c0 = r.c1, .cells = clip.cells };
    var rr = r.r1;
    while (rr <= r.r2) : (rr += 1) {
        var cc = r.c1;
        while (cc <= r.c2) : (cc += 1) {
            const c = wb.cell(sheet, rr, cc);
            try clip.cells.append(gpa, if (c) |x| x.* else null);
            if (cc > r.c1) try clip_text.append(gpa, '\t');
            if (c) |x| {
                var buf: [128]u8 = undefined;
                try clip_text.appendSlice(gpa, wb.shown(x, &buf, 1000).text);
            }
        }
        try clip_text.appendSlice(gpa, "\r\n");
    }
    ui.clipSet(clip_text.items);
    if (cut) try clearCells();
    setStatus("{s} {d} x {d} cells", .{ if (cut) "Cut" else "Copied", rows, cols });
}

fn paste() !void {
    const outside = ui.clipGet(gpa);
    defer if (outside) |o| gpa.free(o);
    var b: Batch = .{};
    defer b.deinit();
    if (outside != null and !std.mem.eql(u8, outside.?, clip_text.items)) {
        // Text, a cell per tab and a row per line, as if typed:
        var r: u32 = row;
        var it = std.mem.splitScalar(u8, std.mem.trimRight(u8, outside.?, "\r\n"), '\n');
        while (it.next()) |raw| : (r += 1) {
            var c: u32 = col;
            var fields = std.mem.splitScalar(u8, std.mem.trimRight(u8, raw, "\r"), '\t');
            while (fields.next()) |f| : (c += 1) {
                if (r >= formula.max_rows or c >= formula.max_cols) continue;
                const old = wb.cell(sheet, r, c);
                const before: ?Cell = if (old) |o| o.* else null;
                if ((try wb.setInput(sheet, r, c, f)) != null) _ = try wb.setInput(sheet, r, c, try std.fmt.allocPrint(wb.alloc(), "'{s}", .{f}));
                const after = wb.cell(sheet, r, c);
                try b.edits.append(gpa, .{ .sheet = sheet, .row = r, .col = c, .old = before, .new = if (after) |x| x.* else null });
            }
        }
        b.done();
        return;
    }
    if (clip.rows == 0) return;
    const dr = @as(i64, row) - clip.r0;
    const dc = @as(i64, col) - clip.c0;
    for (0..clip.rows) |i| {
        for (0..clip.cols) |j| {
            const r: u32 = row + @as(u32, @intCast(i));
            const c: u32 = col + @as(u32, @intCast(j));
            if (r >= formula.max_rows or c >= formula.max_cols) continue;
            const src = clip.cells.items[i * clip.cols + j];
            const new: ?Cell = if (src) |x| try wb.moved(x, dr, dc) else null;
            try b.set(sheet, r, c, new);
        }
    }
    b.done();
    anchor = .{ row + clip.rows - 1, col + clip.cols - 1 };
    setStatus("Pasted {d} x {d} cells", .{ clip.rows, clip.cols });
}

// ROWS AND COLUMNS

fn insertDelete(rows: bool, insert: bool) !void {
    const r = selection();
    const at = if (rows) r.r1 else r.c1;
    const n: i64 = if (rows) r.r2 - r.r1 + 1 else r.c2 - r.c1 + 1;
    const snap = try snapshot();
    wb.insertDelete(sheet, rows, at, if (insert) n else -n) catch |e| {
        var s = snap;
        freeSnapshot(&s);
        return e;
    };
    push(.{ .snap = snap, .row = row, .col = col, .sheet = sheet });
    anchor = null;
    recalc();
    setStatus("{s} {d} {s}{s}", .{ if (insert) "Inserted" else "Deleted", n, if (rows) "row" else "column", if (n > 1) "s" else "" });
}

fn columnWidth() !void {
    var b: [32]u8 = undefined;
    const now_w = std.fmt.bufPrint(&b, "{d}", .{colChars(col)}) catch "";
    const q = ui.prompt("Column width (characters): ", now_w) orelse return;
    const w = std.fmt.parseFloat(f64, std.mem.trim(u8, q, " ")) catch {
        setStatus("Not a number", .{});
        return;
    };
    if (w < 0 or w > 255) return;
    const snap = try snapshot();
    const r = selection();
    var c = r.c1;
    while (c <= r.c2) : (c += 1) try wb.setColWidth(sheet, c, w);
    push(.{ .snap = snap, .row = row, .col = col, .sheet = sheet });
}

// MOVING

fn moveBy(dr: i64, dc: i64) void {
    row = @intCast(std.math.clamp(@as(i64, row) + dr, 0, formula.max_rows - 1));
    col = @intCast(std.math.clamp(@as(i64, col) + dc, 0, formula.max_cols - 1));
}

fn filled(r: u32, c: u32) bool {
    const x = sh().get(r, c) orelse return false;
    return !x.isEmpty();
}

// Ctrl+arrow: to the edge of the data
fn jump(dr: i32, dc: i32) void {
    const s = sh();
    const lim_r = @max(s.n_rows, row + 1);
    const lim_c = @max(s.n_cols, col + 1);
    var r: i64 = row;
    var c: i64 = col;
    const start_filled = filled(row, col);
    const next_filled = blk: {
        const nr = r + dr;
        const nc = c + dc;
        if (nr < 0 or nc < 0) break :blk false;
        break :blk filled(@intCast(nr), @intCast(nc));
    };
    while (true) {
        const nr = r + dr;
        const nc = c + dc;
        if (nr < 0 or nc < 0 or nr >= lim_r or nc >= lim_c) break;
        const f = filled(@intCast(nr), @intCast(nc));
        if (start_filled and next_filled) {
            if (!f) break;
        } else if (f) {
            r = nr;
            c = nc;
            break;
        }
        r = nr;
        c = nc;
    }
    row = @intCast(r);
    col = @intCast(c);
}

fn goTo() void {
    const q = ui.prompt("Go to (B12, Sheet2!A1): ", "") orelse return;
    var ref = std.mem.trim(u8, q, " ");
    if (std.mem.lastIndexOfScalar(u8, ref, '!')) |bang| {
        var name = ref[0..bang];
        if (name.len >= 2 and name[0] == '\'' and name[name.len - 1] == '\'') name = name[1 .. name.len - 1];
        var found = false;
        for (wb.sheets.items, 0..) |s, i| {
            if (std.ascii.eqlIgnoreCase(s.name, name)) {
                switchSheet(@intCast(i));
                found = true;
            }
        }
        if (!found) {
            setStatus("No sheet {s}", .{name});
            return;
        }
        ref = ref[bang + 1 ..];
    }
    const p = formula.parseCell(ref) orelse {
        setStatus("Not a cell: {s}", .{ref});
        return;
    };
    row = p.row;
    col = p.col;
    anchor = null;
}

const Place = struct { top: u32 = 0, left: u32 = 0, row: u32 = 0, col: u32 = 0 };
var places: std.ArrayListUnmanaged(Place) = .{};

fn switchSheet(to: u32) void {
    if (to == sheet or to >= wb.sheets.items.len) return;
    while (places.items.len < wb.sheets.items.len) places.append(gpa, .{}) catch return;
    places.items[sheet] = .{ .top = top_row, .left = left_col, .row = row, .col = col };
    sheet = to;
    const p = places.items[sheet];
    top_row = p.top;
    left_col = p.left;
    row = p.row;
    col = p.col;
    anchor = null;
}

// FINDING

var find_text: [256]u8 = undefined;
var find_len: usize = 0;

fn find(ask: bool) void {
    if (ask or find_len == 0) {
        const q = ui.prompt("Find: ", find_text[0..find_len]) orelse return;
        if (q.len == 0) return;
        find_len = @min(q.len, find_text.len);
        @memcpy(find_text[0..find_len], q[0..find_len]);
    }
    const needle = find_text[0..find_len];
    const s = sh();
    const n_rows = @max(s.n_rows, 1);
    const n_cols = @max(s.n_cols, 1);
    const total = @as(u64, n_rows) * n_cols;
    var i: u64 = 1;
    const startk = @as(u64, @min(row, n_rows - 1)) * n_cols + @min(col, n_cols - 1);
    while (i <= total) : (i += 1) {
        const k = (startk + i) % total;
        const r: u32 = @intCast(k / n_cols);
        const c: u32 = @intCast(k % n_cols);
        const x = s.get(r, c) orelse continue;
        var buf: [128]u8 = undefined;
        var ib: [1024]u8 = undefined;
        if (text.indexOfIgnoreCase(wb.shown(x, &buf, 1000).text, needle) != null or text.indexOfIgnoreCase(wb.input(sheet, r, c, &ib), needle) != null) {
            row = r;
            col = c;
            anchor = null;
            setStatus("Found; F3 finds the next", .{});
            return;
        }
    }
    setStatus("\"{s}\" not found", .{needle});
}

// FILES

fn setPath(p: []const u8) void {
    const n = @min(p.len, path_buf.len);
    @memcpy(path_buf[0..n], p[0..n]);
    path = path_buf[0..n];
    var eb: [8]u8 = undefined;
    const ext = ui.extension(&eb, path.?);
    as_csv = std.mem.eql(u8, ext, ".csv") or std.mem.eql(u8, ext, ".txt") or std.mem.eql(u8, ext, ".tsv");
}

fn stem(p: []const u8) []const u8 {
    const b = ui.baseName(p);
    const dot = std.mem.lastIndexOfScalar(u8, b, '.') orelse b.len;
    return if (dot == 0) b else b[0..dot];
}

fn openFile(p: []const u8) !*xlsx.Workbook {
    var eb: [8]u8 = undefined;
    const ext = ui.extension(&eb, p);
    const bytes = ui.readFile(gpa, p) catch |e| switch (e) {
        error.NotFound => {
            const w = if (std.mem.eql(u8, ext, ".xlsx")) try xlsx.Workbook.new(gpa) else try xlsx.Workbook.fromCsv(gpa, "", stem(p));
            setStatus("New file", .{});
            return w;
        },
        else => return e,
    };
    if (std.mem.startsWith(u8, bytes, "PK")) return xlsx.Workbook.open(gpa, bytes);
    defer gpa.free(bytes);
    return xlsx.Workbook.fromCsv(gpa, bytes, stem(p));
}

fn loaded(w: *xlsx.Workbook, p: ?[]const u8) void {
    wb = w;
    if (p) |x| setPath(x) else {
        path = null;
        as_csv = false;
    }
    if (wb.delim != 0 and p != null) as_csv = true;
    sheet = 0;
    row = 0;
    col = 0;
    top_row = 0;
    left_col = 0;
    anchor = null;
    places.clearRetainingCapacity();
    clearSteps(&undo_steps);
    clearSteps(&redo_steps);
    recalc();
    wb.dirty = false;
}

fn save(ask_name: bool) bool {
    if (ask_name or path == null) {
        const q = ui.prompt("Save as (.xlsx or .csv): ", path orelse "") orelse return false;
        if (q.len == 0) return false;
        setPath(q);
    }
    const p = path.?;
    const data = (if (as_csv) wb.saveCsv(gpa, sheet, wb.delim) else wb.save(gpa)) catch |e| {
        setStatus("Can't save: {s}", .{ui.errorText(e)});
        return false;
    };
    defer gpa.free(data);
    ui.writeFile(p, data) catch |e| {
        setStatus("Can't save {s}: {s}", .{ ui.baseName(p), ui.errorText(e) });
        return false;
    };
    wb.dirty = false;
    if (as_csv and wb.sheets.items.len > 1) {
        setStatus("Saved sheet {s} as {s} (values only)", .{ sh().name, ui.baseName(p) });
    } else setStatus("Saved {s}, {d} bytes", .{ ui.baseName(p), data.len });
    return true;
}

fn keepOrSave() bool {
    if (!wb.dirty) return true;
    return switch (ui.ask("Unsaved changes", "Save the changes first?")) {
        .yes => save(false),
        .no => true,
        .cancel => false,
    };
}

fn newBook() !void {
    if (!keepOrSave()) return;
    const w = try xlsx.Workbook.new(gpa);
    wb.destroy();
    loaded(w, null);
}

fn openAsk() !void {
    if (!keepOrSave()) return;
    const q = ui.prompt("Open: ", "") orelse return;
    if (q.len == 0) return;
    var name_buf: [512]u8 = undefined;
    const name = name_buf[0..@min(q.len, name_buf.len)];
    @memcpy(name, q[0..name.len]);
    const w = openFile(name) catch |e| {
        setStatus("Can't open {s}: {s}", .{ name, ui.errorText(e) });
        return;
    };
    wb.destroy();
    loaded(w, name);
}

// KEYS

const help_lines = [_][]const u8{
    "Arrows, PgUp, PgDn, Home   move; Ctrl+arrows to the data's edge; Shift selects",
    "Typing   a value or =formula into the cell; F2 edits it; Esc cancels",
    "Enter, Tab  take it and move down, right    Del  clear the cells",
    "Ctrl+C / X / V  copy, cut, paste (formulas move)   Ctrl+Z / Y  undo, redo",
    "Ctrl+G  go to a cell     Ctrl+F  find, F3 next",
    "Ctrl+PgUp / PgDn, F6  other sheets",
    "F10 menu: insert and delete rows and columns, column width",
    "Ctrl+S  save    F12  save as (.xlsx, .csv)    Ctrl+N  new    Ctrl+O  open",
    "Ctrl+Q  quit.   Yellow values come from the file (functions not known)",
};

const Cmd = enum { save, save_as, new, open, find, find_next, go_to, ins_row, del_row, ins_col, del_col, width, undo, redo, copy, cut, paste, clear, help, quit };

const menu_items = [_]struct { []const u8, Cmd }{
    .{ "Save                  Ctrl+S", .save },
    .{ "Save as...            F12", .save_as },
    .{ "New                   Ctrl+N", .new },
    .{ "Open...               Ctrl+O", .open },
    .{ "Find...               Ctrl+F", .find },
    .{ "Find next             F3", .find_next },
    .{ "Go to cell...         Ctrl+G", .go_to },
    .{ "Insert rows           Ctrl++", .ins_row },
    .{ "Delete rows           Ctrl+-", .del_row },
    .{ "Insert columns", .ins_col },
    .{ "Delete columns", .del_col },
    .{ "Column width...       Ctrl+W", .width },
    .{ "Undo                  Ctrl+Z", .undo },
    .{ "Redo                  Ctrl+Y", .redo },
    .{ "Copy                  Ctrl+C", .copy },
    .{ "Cut                   Ctrl+X", .cut },
    .{ "Paste                 Ctrl+V", .paste },
    .{ "Clear                 Del", .clear },
    .{ "Help                  F1", .help },
    .{ "Quit                  Ctrl+Q", .quit },
};

fn run(cmd: Cmd) !void {
    switch (cmd) {
        .save => _ = save(false),
        .save_as => _ = save(true),
        .new => try newBook(),
        .open => try openAsk(),
        .find => find(true),
        .find_next => find(false),
        .go_to => goTo(),
        .ins_row => try insertDelete(true, true),
        .del_row => try insertDelete(true, false),
        .ins_col => try insertDelete(false, true),
        .del_col => try insertDelete(false, false),
        .width => try columnWidth(),
        .undo => undoRedo(&undo_steps, &redo_steps, true),
        .redo => undoRedo(&redo_steps, &undo_steps, false),
        .copy => try copyCells(false),
        .cut => try copyCells(true),
        .paste => try paste(),
        .clear => try clearCells(),
        .help => _ = ui.message("NUMZ keys", &help_lines, false),
        .quit => if (keepOrSave()) {
            quit = true;
        },
    }
}

fn menu() !void {
    var names: [menu_items.len][]const u8 = undefined;
    for (menu_items, 0..) |m, i| names[i] = m[0];
    const pick = ui.choose("NUMZ", &names, 0) orelse return;
    try run(menu_items[pick][1]);
}

fn handle(k: ui.Key) void {
    handleKey(k) catch |e| setStatus("{s}", .{ui.errorText(e)});
}

fn editKey(k: ui.Key) !void {
    switch (k.code) {
        K.esc => editing = false,
        K.enter => if (try commitEdit()) moveBy(if (k.shift) -1 else 1, 0),
        K.tab => if (try commitEdit()) moveBy(0, if (k.shift) -1 else 1),
        K.up, K.down => if (try commitEdit()) moveBy(if (k.code == K.up) -1 else 1, 0),
        else => _ = line.edit(k),
    }
}

fn handleKey(k: ui.Key) !void {
    if (k.code == K.resized) {
        _ = screen.resize();
        return;
    }
    if (editing) return editKey(k);
    const code = k.code;
    const moving = switch (code) {
        K.up, K.down, K.left, K.right, K.page_up, K.page_down, K.home, K.end => true,
        else => false,
    };
    if (moving and !(k.ctrl and (code == K.page_up or code == K.page_down))) {
        if (k.shift) {
            if (anchor == null) anchor = .{ row, col };
        } else anchor = null;
        const page: i64 = @max(gridRows() -| 1, 1);
        switch (code) {
            K.up => if (k.ctrl) jump(-1, 0) else moveBy(-1, 0),
            K.down => if (k.ctrl) jump(1, 0) else moveBy(1, 0),
            K.left => if (k.ctrl) jump(0, -1) else moveBy(0, -1),
            K.right => if (k.ctrl) jump(0, 1) else moveBy(0, 1),
            K.page_up => {
                moveBy(-page, 0);
                top_row -|= @intCast(page);
            },
            K.page_down => {
                moveBy(page, 0);
                top_row += @intCast(page);
            },
            K.home => {
                col = 0;
                if (k.ctrl) row = 0;
            },
            K.end => if (k.ctrl) {
                row = sh().n_rows -| 1;
                col = sh().n_cols -| 1;
            } else {
                col = sh().n_cols -| 1;
            },
            else => {},
        }
        return;
    }
    switch (code) {
        K.esc => anchor = null,
        K.enter => moveBy(if (k.shift) -1 else 1, 0),
        K.tab => moveBy(0, if (k.shift) -1 else 1),
        K.delete => try clearCells(),
        K.backspace => beginEdit(""),
        K.page_up => switchSheet(if (sheet == 0) @intCast(wb.sheets.items.len - 1) else sheet - 1),
        K.page_down => switchSheet(@intCast((sheet + 1) % wb.sheets.items.len)),
        else => {
            if (code == ui.f(2)) {
                var ib: [1024]u8 = undefined;
                beginEdit(wb.input(sheet, row, col, &ib));
            } else if (code == ui.f(6)) {
                switchSheet(@intCast((sheet + 1) % wb.sheets.items.len));
            } else if (code == ui.ctrl('s')) {
                try run(.save);
            } else if (code == ui.f(12)) {
                try run(.save_as);
            } else if (code == ui.ctrl('n')) {
                try run(.new);
            } else if (code == ui.ctrl('o')) {
                try run(.open);
            } else if (code == ui.ctrl('f')) {
                try run(.find);
            } else if (code == ui.f(3)) {
                try run(.find_next);
            } else if (code == ui.ctrl('g')) {
                try run(.go_to);
            } else if (code == ui.ctrl('w')) {
                try run(.width);
            } else if (code == ui.ctrl('z')) {
                try run(.undo);
            } else if (code == ui.ctrl('y')) {
                try run(.redo);
            } else if (code == ui.ctrl('c')) {
                try run(.copy);
            } else if (code == ui.ctrl('x')) {
                try run(.cut);
            } else if (code == ui.ctrl('v')) {
                try run(.paste);
            } else if (code == ui.ctrl('a')) {
                anchor = .{ 0, 0 };
                row = sh().n_rows -| 1;
                col = sh().n_cols -| 1;
            } else if (code == ui.ctrl('q')) {
                try run(.quit);
            } else if (code == ui.f(1)) {
                try run(.help);
            } else if (code == ui.f(10)) {
                try menu();
            } else if (k.ctrl and (code == '+' or code == '=')) {
                try run(.ins_row);
            } else if (k.ctrl and code == '-') {
                try run(.del_row);
            } else if (k.char()) |c| {
                if (k.ctrl and !k.alt) return;
                // Typing starts an entry:
                var b: [4]u8 = undefined;
                beginEdit(text.encode(c, &b));
                anchor = null;
            }
        },
    }
}

pub fn main(args: []const u8) u8 {
    if (zdos.outputRedirected()) {
        zdos.print("NUMZ: output is redirected, the grid needs the screen\n");
        return 1;
    }
    if (ui.argument(args)) |name| {
        const w = openFile(name) catch |e| {
            zdos.printf("NUMZ: can't open {s}: {s}\n", .{ name, ui.errorText(e) });
            return 1;
        };
        loaded(w, name);
    } else {
        const w = xlsx.Workbook.new(gpa) catch {
            zdos.print("NUMZ: out of memory\n");
            return 1;
        };
        loaded(w, null);
    }
    if (!screen.resize()) {
        zdos.print("NUMZ: out of memory\n");
        return 1;
    }
    screen.enter();
    ui.redraw = redrawAll;
    if (status_len == 0) setStatus("F1 help, F10 menu, Ctrl+Q quit", .{});
    while (!quit) {
        refresh();
        handle(ui.read());
        while (!quit) handle(ui.poll() orelse break);
    }
    screen.leave();
    return 0;
}
