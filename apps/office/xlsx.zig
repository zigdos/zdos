// Workbooks (ECMA-376) and delimited text
const std = @import("std");
pub const xml = @import("xml.zig");
pub const package = @import("package.zig");
pub const formula = @import("formula.zig");
pub const numfmt = @import("numfmt.zig");
pub const csv = @import("csv.zig");
pub const text = @import("text.zig");

const Allocator = std.mem.Allocator;
const Package = package.Package;
const Value = formula.Value;
const Area = formula.Area;
const List = std.ArrayList(u8);

const s_uri = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
const s_uri_strict = "http://purl.oclc.org/ooxml/spreadsheetml/main";
const rel_uri = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";

pub fn key(row: u32, col: u32) u64 {
    return (@as(u64, row) << 14) | col;
}

pub fn keyRow(k: u64) u32 {
    return @intCast(k >> 14);
}

pub fn keyCol(k: u64) u32 {
    return @intCast(k & 0x3FFF);
}

pub const Cell = struct {
    value: Value = .empty,
    // As stored (with "_xlfn." prefixes), without "=":
    ftext: ?[]const u8 = null,
    compiled: ?*formula.Formula = null,
    bad_formula: bool = false,
    style: u32 = 0,
    // The XML as read; null: written anew
    raw: ?[]const u8 = null,
    // A formula's value in the file:
    cached: Value = .empty,
    shared: bool = false,
    array: bool = false,
    // A CSV field as read:
    field: ?[]const u8 = null,

    pub fn isEmpty(c: Cell) bool {
        return c.ftext == null and c.value == .empty;
    }

    // Shown from the file, not calculated:
    pub fn keepsCached(c: Cell) bool {
        if (c.ftext == null) return false;
        if (c.array or c.bad_formula) return true;
        if (c.compiled) |f| return f.unknown;
        return false;
    }
};

pub const Col = struct { min: u32, max: u32, width: f64, hidden: bool = false, attrs: []const u8 = "" };

const Span = struct { start: usize, end: usize };

pub const Sheet = struct {
    name: []const u8,
    part: []const u8 = "",
    src: []const u8 = "",
    ns: xml.Ns = .{ .prefix = "" },
    cells: std.AutoHashMapUnmanaged(u64, Cell) = .{},
    // A row's attributes but r and spans:
    rows: std.AutoHashMapUnmanaged(u32, []const u8) = .{},
    cols: std.ArrayListUnmanaged(Col) = .{},
    merges: std.ArrayListUnmanaged(Area) = .{},
    default_width: f64 = 8.43,
    freeze_rows: u32 = 0,
    freeze_cols: u32 = 0,
    data: ?Span = null,
    dim: ?Span = null,
    merge_el: ?Span = null,
    cols_el: ?Span = null,
    modified: bool = false,
    layout: bool = false,
    // Has tables or pivot tables (their ranges don't move):
    fixed: bool = false,
    // Rows and columns in use:
    n_rows: u32 = 0,
    n_cols: u32 = 0,

    pub fn get(s: *const Sheet, row: u32, col: u32) ?*Cell {
        return s.cells.getPtr(key(row, col));
    }

    pub fn colWidth(s: *const Sheet, col: u32) f64 {
        for (s.cols.items) |c| {
            if (col + 1 >= c.min and col + 1 <= c.max) return if (c.hidden) 0 else c.width;
        }
        return s.default_width;
    }

    // The merged area with its top left cell here:
    pub fn mergeAt(s: *const Sheet, row: u32, col: u32) ?Area {
        for (s.merges.items) |m| {
            if (row >= m.r1 and row <= m.r2 and col >= m.c1 and col <= m.c2) return m;
        }
        return null;
    }

    fn grow(s: *Sheet, row: u32, col: u32) void {
        s.n_rows = @max(s.n_rows, row + 1);
        s.n_cols = @max(s.n_cols, col + 1);
    }

    fn recount(s: *Sheet) void {
        s.n_rows = 0;
        s.n_cols = 0;
        var it = s.cells.iterator();
        while (it.next()) |e| s.grow(keyRow(e.key_ptr.*), keyCol(e.key_ptr.*));
    }
};

pub const Name = struct { name: []const u8, text: []const u8, sheet: ?u32 };

pub const Error = error{ BadXml, BadZip, Unsupported, OutOfMemory, NotWorkbook, HasTables };

pub const Align = enum { left, right, center };

pub const Shown = struct { text: []const u8, alignment: Align, cached: bool = false };

pub const Workbook = struct {
    gpa: Allocator,
    arena: std.heap.ArenaAllocator,
    calc: std.heap.ArenaAllocator,
    pkg: Package,
    has_pkg: bool = false,
    sheets: std.ArrayListUnmanaged(Sheet) = .{},
    sst: []const []const u8 = &.{},
    xf_fmt: []const u32 = &.{},
    fmts: std.AutoHashMapUnmanaged(u32, []const u8) = .{},
    // The cell formats (<xf>) as written, and the part they're in:
    xf_raw: []const []const u8 = &.{},
    styles_part: []const u8 = "",
    // Made here (typed dates): formats and cell formats to add to
    // the styles on saving, and the cell formats made from others
    new_fmts: std.ArrayListUnmanaged(struct { id: u32, code: []const u8 }) = .{},
    new_xfs: std.ArrayListUnmanaged([]const u8) = .{},
    derived: std.ArrayListUnmanaged(struct { base: u32, code: []const u8, xf: u32 }) = .{},
    names: std.ArrayListUnmanaged(Name) = .{},
    wb_part: []const u8 = "xl/workbook.xml",
    date1904: bool = false,
    // CSV: its delimiter, line ends; 0: a workbook
    delim: u8 = 0,
    crlf: bool = true,
    // From the last calculation:
    cycles: u32 = 0,
    cycle_at: ?struct { sheet: u32, row: u32, col: u32 } = null,
    // Changed since opened or saved:
    dirty: bool = false,
    // The file's bytes, freed with the workbook:
    owned: ?[]const u8 = null,

    pub fn alloc(self: *Workbook) Allocator {
        return self.arena.allocator();
    }

    fn init(gpa: Allocator) Workbook {
        return .{
            .gpa = gpa,
            .arena = std.heap.ArenaAllocator.init(gpa),
            .calc = std.heap.ArenaAllocator.init(gpa),
            .pkg = Package.initEmpty(gpa),
        };
    }

    pub fn destroy(self: *Workbook) void {
        const gpa = self.gpa;
        for (self.sheets.items) |*s| {
            s.cells.deinit(gpa);
            s.rows.deinit(gpa);
            s.cols.deinit(gpa);
            s.merges.deinit(gpa);
        }
        self.sheets.deinit(gpa);
        self.fmts.deinit(gpa);
        self.new_fmts.deinit(gpa);
        self.new_xfs.deinit(gpa);
        self.derived.deinit(gpa);
        self.names.deinit(gpa);
        self.pkg.deinit();
        self.calc.deinit();
        self.arena.deinit();
        if (self.owned) |b| gpa.free(b);
        gpa.destroy(self);
    }

    fn create(gpa: Allocator) Error!*Workbook {
        const wb = try gpa.create(Workbook);
        wb.* = init(gpa);
        return wb;
    }

    // An empty workbook of one sheet
    pub fn new(gpa: Allocator) Error!*Workbook {
        const wb = try create(gpa);
        errdefer wb.destroy();
        try wb.sheets.append(gpa, .{ .name = "Sheet1" });
        return wb;
    }

    // OPENING

    // The bytes (in gpa's memory) belong to the workbook from
    // here on, even on errors
    pub fn open(gpa: Allocator, bytes: []const u8) Error!*Workbook {
        const wb = create(gpa) catch |e| {
            gpa.free(bytes);
            return e;
        };
        errdefer wb.destroy();
        wb.owned = bytes;
        wb.pkg.deinit();
        wb.pkg = Package.initEmpty(gpa);
        wb.pkg = try Package.open(gpa, bytes);
        wb.has_pkg = true;
        try wb.load();
        return wb;
    }

    pub fn fromCsv(gpa: Allocator, bytes: []const u8, name: []const u8) Error!*Workbook {
        const wb = try create(gpa);
        errdefer wb.destroy();
        const a = wb.alloc();
        wb.delim = csv.detect(bytes);
        wb.crlf = std.mem.indexOf(u8, bytes, "\r\n") != null or std.mem.indexOfScalar(u8, bytes, '\n') == null;
        try wb.sheets.append(gpa, .{ .name = try a.dupe(u8, name) });
        const s = &wb.sheets.items[0];
        var r = csv.Reader.init(bytes, wb.delim);
        var row: u32 = 0;
        var col: u32 = 0;
        while (r.next()) |f| {
            const q = try csv.unquote(a, f);
            // The text is the workbook's (the bytes may go):
            const v = if (q.ptr == f.raw.ptr) try a.dupe(u8, q) else q;
            if (v.len > 0 and row < formula.max_rows and col < formula.max_cols) {
                var c: Cell = .{ .field = v };
                c.value = if (!f.quoted) if (formula.parseNumber(v)) |n| (if (std.mem.indexOfScalar(u8, v, '%') == null) Value{ .number = n } else Value{ .string = v }) else Value{ .string = v } else Value{ .string = v };
                try s.cells.put(gpa, key(row, col), c);
                s.grow(row, col);
            }
            col += 1;
            if (f.eol) {
                row += 1;
                col = 0;
            }
        }
        return wb;
    }

    fn load(self: *Workbook) Error!void {
        const a = self.alloc();
        if (try self.pkg.read("_rels/.rels")) |r| {
            const rels = package.parseRels(a, r) catch return error.BadXml;
            if (package.relOfType(rels, "/officeDocument")) |rel| {
                var b: [512]u8 = undefined;
                self.wb_part = try a.dupe(u8, package.resolve(&b, "", rel.target));
            }
        }
        const wsrc = (try self.pkg.read(self.wb_part)) orelse return error.NotWorkbook;
        var nb: [512]u8 = undefined;
        const rels_text = (try self.pkg.read(package.relsName(&nb, self.wb_part))) orelse "";
        const rels = package.parseRels(a, rels_text) catch &.{};
        var b: [512]u8 = undefined;
        if (package.relOfType(rels, "/sharedStrings")) |rel| {
            if (try self.pkg.read(package.resolve(&b, self.wb_part, rel.target))) |s| try self.parseStrings(s);
        }
        if (package.relOfType(rels, "/styles")) |rel| {
            const part = package.resolve(&b, self.wb_part, rel.target);
            self.styles_part = try a.dupe(u8, part);
            if (try self.pkg.read(part)) |s| self.parseStyles(s) catch {};
        }
        try self.parseWorkbook(wsrc, rels);
        if (self.sheets.items.len == 0) return error.NotWorkbook;
        for (self.sheets.items) |*s| {
            const src = (try self.pkg.read(s.part)) orelse return error.NotWorkbook;
            s.src = src;
            try self.parseSheet(s, true);
            if (try self.pkg.read(package.relsName(&nb, s.part))) |sr| {
                const srels = package.parseRels(a, sr) catch &.{};
                s.fixed = package.relOfType(srels, "/table") != null or package.relOfType(srels, "/pivotTable") != null;
            }
        }
    }

    fn parseWorkbook(self: *Workbook, src: []const u8, rels: []const package.Rel) Error!void {
        const a = self.alloc();
        var r = xml.Reader.init(src);
        var ns: xml.Ns = .{ .prefix = "" };
        var sheet_ids = std.ArrayList(u32).init(a);
        while (true) {
            const t = try r.next();
            if (t.kind == .eof) break;
            if (t.kind != .start) continue;
            const l = xml.localName(t.name);
            if (std.mem.eql(u8, l, "workbook")) {
                ns = .{ .prefix = xml.prefixFor(t.attrs, s_uri) orelse xml.prefixFor(t.attrs, s_uri_strict) orelse "" };
            } else if (ns.is(t.name, "workbookPr")) {
                const v = xml.attr(t.attrs, "date1904") orelse "";
                self.date1904 = std.mem.eql(u8, v, "1") or std.mem.eql(u8, v, "true");
            } else if (ns.is(t.name, "sheet")) {
                const id = xml.attrLocal(t.attrs, "id") orelse "";
                const rel = package.relById(rels, id) orelse continue;
                // Worksheets only (no chart or dialog sheets):
                if (!std.mem.endsWith(u8, rel.type, "/worksheet")) continue;
                var b: [512]u8 = undefined;
                try self.sheets.append(self.gpa, .{
                    .name = try xml.decodeAlloc(a, xml.attr(t.attrs, "name") orelse "Sheet"),
                    .part = try a.dupe(u8, package.resolve(&b, self.wb_part, rel.target)),
                });
                try sheet_ids.append(@intCast(self.sheets.items.len - 1));
            } else if (ns.is(t.name, "definedName") and !t.empty) {
                const body = try r.next();
                if (body.kind != .text) continue;
                const local = xml.attr(t.attrs, "localSheetId");
                const sheet: ?u32 = if (local) |v| std.fmt.parseInt(u32, v, 10) catch null else null;
                try self.names.append(self.gpa, .{
                    .name = try xml.decodeAlloc(a, xml.attr(t.attrs, "name") orelse ""),
                    .text = try xml.decodeAlloc(a, body.text),
                    .sheet = sheet,
                });
            }
        }
    }

    fn parseStrings(self: *Workbook, src: []const u8) Error!void {
        const a = self.alloc();
        var list = std.ArrayList([]const u8).init(a);
        var r = xml.Reader.init(src);
        var buf = List.init(a);
        while (true) {
            const t = try r.next();
            if (t.kind == .eof) break;
            if (t.kind != .start or !std.mem.eql(u8, xml.localName(t.name), "si")) continue;
            buf.clearRetainingCapacity();
            if (!t.empty) try richText(&r, &buf);
            try list.append(try decodeEscapes(a, buf.items));
        }
        self.sst = try list.toOwnedSlice();
    }

    fn parseStyles(self: *Workbook, src: []const u8) Error!void {
        const a = self.alloc();
        var r = xml.Reader.init(src);
        var xfs = std.ArrayList(u32).init(a);
        var raws = std.ArrayList([]const u8).init(a);
        var in_cell_xfs = false;
        while (true) {
            const t = try r.next();
            if (t.kind == .eof) break;
            const l = xml.localName(t.name);
            if (t.kind == .end and std.mem.eql(u8, l, "cellXfs")) in_cell_xfs = false;
            if (t.kind != .start) continue;
            if (std.mem.eql(u8, l, "numFmt")) {
                const id = std.fmt.parseInt(u32, xml.attr(t.attrs, "numFmtId") orelse "", 10) catch continue;
                try self.fmts.put(self.gpa, id, try xml.decodeAlloc(a, xml.attr(t.attrs, "formatCode") orelse ""));
            } else if (std.mem.eql(u8, l, "cellXfs")) {
                in_cell_xfs = !t.empty;
            } else if (std.mem.eql(u8, l, "xf") and in_cell_xfs) {
                try xfs.append(std.fmt.parseInt(u32, xml.attr(t.attrs, "numFmtId") orelse "0", 10) catch 0);
                const end = try r.skip(t);
                try raws.append(src[t.start..end.end]);
            }
        }
        self.xf_fmt = try xfs.toOwnedSlice();
        self.xf_raw = try raws.toOwnedSlice();
    }

    // A cell format as base's with the number format code: base itself
    // if it has it, else one made (once) and added to the styles when
    // saved
    pub fn styleWithFormat(self: *Workbook, base: u32, code: []const u8) Error!u32 {
        if (std.mem.eql(u8, self.fmtCode(base), code)) return base;
        const a0 = self.alloc();
        // no styles read (a new workbook, CSV): the default one is
        // format 0, as the style sheet written for them has:
        if (self.xf_fmt.len == 0) {
            self.xf_fmt = try a0.dupe(u32, &.{0});
            self.xf_raw = try a0.dupe([]const u8, &.{default_xf});
        }
        for (self.derived.items) |d| {
            if (d.base == base and std.mem.eql(u8, d.code, code)) return d.xf;
        }
        const a = a0;
        // the format's id: one the file has with that code, else new:
        var id: ?u32 = null;
        var top: u32 = 163;
        var it = self.fmts.iterator();
        while (it.next()) |e| {
            top = @max(top, e.key_ptr.*);
            if (std.mem.eql(u8, e.value_ptr.*, code)) id = e.key_ptr.*;
        }
        const fid = id orelse blk: {
            const n = top + 1;
            const kept = try a.dupe(u8, code);
            try self.fmts.put(self.gpa, n, kept);
            try self.new_fmts.append(self.gpa, .{ .id = n, .code = kept });
            break :blk n;
        };
        // base's <xf> with that number format:
        const from = if (base < self.xf_raw.len) self.xf_raw[base] else default_xf;
        const raw = try withNumFmt(a, from, fid);
        const index: u32 = @intCast(self.xf_fmt.len);
        const fmts = try a.alloc(u32, self.xf_fmt.len + 1);
        @memcpy(fmts[0..self.xf_fmt.len], self.xf_fmt);
        fmts[index] = fid;
        self.xf_fmt = fmts;
        const raws = try a.alloc([]const u8, index + 1);
        @memcpy(raws[0..self.xf_raw.len], self.xf_raw);
        // (formats the file had no <xf> for: the default's):
        for (self.xf_raw.len..index) |k| raws[k] = from;
        raws[index] = raw;
        self.xf_raw = raws;
        try self.new_xfs.append(self.gpa, raw);
        try self.derived.append(self.gpa, .{ .base = base, .code = try a.dupe(u8, code), .xf = index });
        return index;
    }

    const Master = struct { text: []const u8, row: u32, col: u32 };

    // Spans of the parts the save replaces; cells too if load
    fn parseSheet(self: *Workbook, s: *Sheet, load_cells: bool) Error!void {
        const a = self.alloc();
        const gpa = self.gpa;
        var r = xml.Reader.init(s.src);
        var masters = std.AutoHashMap(u32, Master).init(gpa);
        defer masters.deinit();
        var pending = std.ArrayList(struct { k: u64, si: u32 }).init(gpa);
        defer pending.deinit();
        var buf = List.init(gpa);
        defer buf.deinit();
        while (true) {
            const t = try r.next();
            if (t.kind == .eof) break;
            if (t.kind != .start) continue;
            const l = xml.localName(t.name);
            if (std.mem.eql(u8, l, "worksheet")) {
                s.ns = .{ .prefix = try a.dupe(u8, xml.prefixFor(t.attrs, s_uri) orelse xml.prefixFor(t.attrs, s_uri_strict) orelse "") };
                continue;
            }
            const ns = s.ns;
            const sl = ns.local(t.name) orelse {
                _ = try r.skip(t);
                continue;
            };
            if (std.mem.eql(u8, sl, "dimension")) {
                const e = try r.skip(t);
                s.dim = .{ .start = t.start, .end = e.end };
            } else if (std.mem.eql(u8, sl, "sheetViews") and !t.empty) {
                // Frozen panes:
                const e_start = r.pos;
                const e = try r.skip(t);
                var vr = xml.Reader.init(s.src[e_start..e.start]);
                while (true) {
                    const v = vr.next() catch break;
                    if (v.kind == .eof) break;
                    if (v.kind != .start or !ns.is(v.name, "pane")) continue;
                    const state = xml.attr(v.attrs, "state") orelse "";
                    if (!std.mem.startsWith(u8, state, "frozen")) continue;
                    s.freeze_cols = @intFromFloat(@max(0, std.fmt.parseFloat(f64, xml.attr(v.attrs, "xSplit") orelse "0") catch 0));
                    s.freeze_rows = @intFromFloat(@max(0, std.fmt.parseFloat(f64, xml.attr(v.attrs, "ySplit") orelse "0") catch 0));
                    break;
                }
            } else if (std.mem.eql(u8, sl, "sheetFormatPr")) {
                if (xml.attr(t.attrs, "defaultColWidth")) |w| s.default_width = std.fmt.parseFloat(f64, w) catch 8.43;
                _ = try r.skip(t);
            } else if (std.mem.eql(u8, sl, "cols")) {
                const e = try r.skip(t);
                s.cols_el = .{ .start = t.start, .end = e.end };
                if (load_cells) try self.parseCols(s, s.src[t.start..e.end]);
            } else if (std.mem.eql(u8, sl, "mergeCells")) {
                const e = try r.skip(t);
                s.merge_el = .{ .start = t.start, .end = e.end };
                if (!load_cells) continue;
                var mr = xml.Reader.init(s.src[t.start..e.end]);
                while (true) {
                    const m = mr.next() catch break;
                    if (m.kind == .eof) break;
                    if (m.kind != .start or !ns.is(m.name, "mergeCell")) continue;
                    if (parseArea(xml.attr(m.attrs, "ref") orelse "")) |ar| try s.merges.append(gpa, ar);
                }
            } else if (std.mem.eql(u8, sl, "sheetData")) {
                if (t.empty) {
                    s.data = .{ .start = t.start, .end = t.end };
                    continue;
                }
                if (!load_cells) {
                    const e = try r.skip(t);
                    s.data = .{ .start = t.start, .end = e.end };
                    continue;
                }
                var row: u32 = 0;
                var first_row = true;
                while (try r.child()) |rt| {
                    if (!ns.is(rt.name, "row")) {
                        _ = try r.skip(rt);
                        continue;
                    }
                    if (xml.attr(rt.attrs, "r")) |rv| {
                        row = (std.fmt.parseInt(u32, rv, 10) catch 1) -| 1;
                    } else if (!first_row) row += 1;
                    first_row = false;
                    const attrs = try rowAttrs(a, rt.attrs);
                    if (attrs.len > 0) try s.rows.put(gpa, row, attrs);
                    if (rt.empty) continue;
                    var col: u32 = 0;
                    var first_col = true;
                    while (try r.child()) |ct| {
                        if (!ns.is(ct.name, "c")) {
                            _ = try r.skip(ct);
                            continue;
                        }
                        if (xml.attr(ct.attrs, "r")) |rv| {
                            if (formula.parseCell(rv)) |p| {
                                col = p.col;
                                row = p.row;
                            }
                        } else if (!first_col) col += 1;
                        first_col = false;
                        try self.parseCell(s, &r, ct, row, col, &masters, &pending, &buf);
                    }
                }
                s.data = .{ .start = t.start, .end = r.pos };
            } else _ = try r.skip(t);
        }
        // Shared formulas, the master's moved to each cell:
        for (pending.items) |p| {
            const c = s.cells.getPtr(p.k) orelse continue;
            const m = masters.get(p.si) orelse {
                c.bad_formula = true;
                continue;
            };
            const dr = @as(i64, keyRow(p.k)) - m.row;
            const dc = @as(i64, keyCol(p.k)) - m.col;
            c.ftext = try formula.moveRefs(a, m.text, .{ .offset = .{ .dr = dr, .dc = dc } }, "", true);
        }
    }

    fn parseCols(self: *Workbook, s: *Sheet, el: []const u8) Error!void {
        var r = xml.Reader.init(el);
        while (true) {
            const t = r.next() catch break;
            if (t.kind == .eof) break;
            if (t.kind != .start or !s.ns.is(t.name, "col")) continue;
            var other = List.init(self.alloc());
            var it = xml.attrs(t.attrs);
            while (it.next()) |at| {
                const known = [_][]const u8{ "min", "max", "width", "customWidth" };
                var skip = false;
                for (known) |k| skip = skip or std.mem.eql(u8, at.name, k);
                if (skip) continue;
                try other.append(' ');
                try other.appendSlice(t.attrs[at.start..at.end]);
            }
            const hidden = xml.attr(t.attrs, "hidden") orelse "";
            try s.cols.append(self.gpa, .{
                .min = std.fmt.parseInt(u32, xml.attr(t.attrs, "min") orelse "1", 10) catch 1,
                .max = std.fmt.parseInt(u32, xml.attr(t.attrs, "max") orelse "1", 10) catch 1,
                .width = std.fmt.parseFloat(f64, xml.attr(t.attrs, "width") orelse "") catch s.default_width,
                .hidden = std.mem.eql(u8, hidden, "1") or std.mem.eql(u8, hidden, "true"),
                .attrs = other.items,
            });
        }
    }

    fn parseCell(self: *Workbook, s: *Sheet, r: *xml.Reader, ct: xml.Token, row: u32, col: u32, masters: *std.AutoHashMap(u32, Master), pending: anytype, buf: *List) Error!void {
        const a = self.alloc();
        const ns = s.ns;
        var c: Cell = .{};
        c.style = std.fmt.parseInt(u32, xml.attr(ct.attrs, "s") orelse "0", 10) catch 0;
        const t = xml.attr(ct.attrs, "t") orelse "n";
        var v_raw: ?[]const u8 = null;
        var inline_text: ?[]const u8 = null;
        var shared_si: ?u32 = null;
        if (!ct.empty) {
            while (try r.child()) |e| {
                const l = ns.local(e.name) orelse "";
                if (std.mem.eql(u8, l, "v")) {
                    v_raw = try elementText(r, e);
                } else if (std.mem.eql(u8, l, "f")) {
                    const ft = xml.attr(e.attrs, "t") orelse "normal";
                    const body = try elementText(r, e);
                    const ftext = try xml.decodeAlloc(a, body);
                    if (std.mem.eql(u8, ft, "shared")) {
                        c.shared = true;
                        const si = std.fmt.parseInt(u32, xml.attr(e.attrs, "si") orelse "", 10) catch null;
                        if (si) |x| {
                            if (ftext.len > 0) {
                                try masters.put(x, .{ .text = ftext, .row = row, .col = col });
                                c.ftext = ftext;
                            } else {
                                shared_si = x;
                                c.ftext = "";
                            }
                        } else c.ftext = ftext;
                    } else {
                        c.ftext = ftext;
                        if (std.mem.eql(u8, ft, "array") or std.mem.eql(u8, ft, "dataTable")) c.array = true;
                    }
                } else if (std.mem.eql(u8, l, "is")) {
                    buf.clearRetainingCapacity();
                    if (!e.empty) try richText(r, buf);
                    inline_text = try decodeEscapes(a, buf.items);
                } else _ = try r.skip(e);
            }
        }
        const e = r.pos;
        c.raw = s.src[ct.start..e];
        const vtext = if (v_raw) |v| try xml.decodeAlloc(a, v) else null;
        if (std.mem.eql(u8, t, "s")) {
            const i = std.fmt.parseInt(usize, vtext orelse "", 10) catch std.math.maxInt(usize);
            c.value = if (i < self.sst.len) .{ .string = self.sst[i] } else .empty;
        } else if (std.mem.eql(u8, t, "inlineStr")) {
            c.value = .{ .string = inline_text orelse "" };
        } else if (std.mem.eql(u8, t, "str") or std.mem.eql(u8, t, "d")) {
            c.value = if (vtext) |x| .{ .string = try decodeEscapes(a, x) } else .empty;
        } else if (std.mem.eql(u8, t, "b")) {
            c.value = if (vtext) |x| .{ .boolean = std.mem.eql(u8, x, "1") or std.mem.eql(u8, x, "true") } else .empty;
        } else if (std.mem.eql(u8, t, "e")) {
            c.value = .{ .err = formula.parseError(vtext orelse "") orelse .value };
        } else if (vtext) |x| {
            c.value = if (std.fmt.parseFloat(f64, std.mem.trim(u8, x, " "))) |n| .{ .number = n } else |_| .empty;
        }
        if (c.ftext != null) c.cached = c.value;
        if (c.isEmpty() and c.style == 0 and c.raw.?.len == 0) return;
        const k = key(row, col);
        try s.cells.put(self.gpa, k, c);
        if (shared_si) |si| try pending.append(.{ .k = k, .si = si });
        if (!c.isEmpty()) s.grow(row, col);
    }

    // NAMES FOR FORMULAS

    fn sheetIndex(ctx: *const anyopaque, name: []const u8) ?u32 {
        const self: *const Workbook = @ptrCast(@alignCast(ctx));
        for (self.sheets.items, 0..) |s, i| {
            if (std.ascii.eqlIgnoreCase(s.name, name)) return @intCast(i);
        }
        return null;
    }

    fn definedName(ctx: *const anyopaque, name: []const u8, sheet: u32) ?[]const u8 {
        const self: *const Workbook = @ptrCast(@alignCast(ctx));
        var global: ?[]const u8 = null;
        for (self.names.items) |n| {
            if (!std.ascii.eqlIgnoreCase(n.name, name)) continue;
            if (n.sheet) |s| {
                if (s == sheet) return n.text;
            } else global = n.text;
        }
        return global;
    }

    fn names_(self: *Workbook) formula.Names {
        return .{ .ctx = self, .sheet = sheetIndex, .defined = definedName };
    }

    fn compile(self: *Workbook, sheet: u32, c: *Cell) void {
        if (c.compiled != null or c.bad_formula) return;
        const src = c.ftext orelse return;
        const f = self.alloc().create(formula.Formula) catch return;
        f.* = formula.compile(self.alloc(), src, self.names_(), sheet) catch {
            c.bad_formula = true;
            return;
        };
        c.compiled = f;
    }

    // CALCULATION

    fn cellValue(ctx: *const anyopaque, sheet: u32, row: u32, col: u32) Value {
        const self: *const Workbook = @ptrCast(@alignCast(ctx));
        if (sheet >= self.sheets.items.len) return .{ .err = .ref };
        const c = self.sheets.items[sheet].cells.getPtr(key(row, col)) orelse return .empty;
        return c.value;
    }

    fn usedOf(ctx: *const anyopaque, sheet: u32) [2]u32 {
        const self: *const Workbook = @ptrCast(@alignCast(ctx));
        if (sheet >= self.sheets.items.len) return .{ 0, 0 };
        const s = &self.sheets.items[sheet];
        return .{ s.n_rows, s.n_cols };
    }

    const FCell = struct { sheet: u32, k: u64, cell: *Cell };

    // Every formula, each after the cells it reads; formulas in a
    // cycle get #REF!. now: the serial date and time
    pub fn recalc(self: *Workbook, now: f64) Error!void {
        const gpa = self.gpa;
        var fl = std.ArrayList(FCell).init(gpa);
        defer fl.deinit();
        for (self.sheets.items, 0..) |*s, si| {
            var it = s.cells.iterator();
            while (it.next()) |e| {
                if (e.value_ptr.ftext == null) continue;
                self.compile(@intCast(si), e.value_ptr);
                try fl.append(.{ .sheet = @intCast(si), .k = e.key_ptr.*, .cell = e.value_ptr });
            }
        }
        // By sheet, row, column, to find those in an area:
        std.sort.pdq(FCell, fl.items, {}, struct {
            fn lt(_: void, x: FCell, y: FCell) bool {
                if (x.sheet != y.sheet) return x.sheet < y.sheet;
                return x.k < y.k;
            }
        }.lt);
        const n = fl.items.len;
        const indeg = try gpa.alloc(u32, n);
        defer gpa.free(indeg);
        @memset(indeg, 0);
        // Edges reader <- read, as pairs:
        var edges = std.ArrayList([2]u32).init(gpa);
        defer edges.deinit();
        for (fl.items, 0..) |f, i| {
            const comp = f.cell.compiled orelse continue;
            if (f.cell.keepsCached()) continue;
            for (comp.deps) |d| {
                if (d.sheet >= self.sheets.items.len) continue;
                var j = lowerBound(fl.items, d.sheet, key(d.r1, 0));
                while (j < n and fl.items[j].sheet == d.sheet and keyRow(fl.items[j].k) <= d.r2) : (j += 1) {
                    const c = keyCol(fl.items[j].k);
                    if (c < d.c1 or c > d.c2) continue;
                    try edges.append(.{ @intCast(j), @intCast(i) });
                    indeg[i] += 1;
                }
            }
        }
        // Readers of each cell, packed:
        const starts = try gpa.alloc(u32, n + 1);
        defer gpa.free(starts);
        @memset(starts, 0);
        for (edges.items) |e| starts[e[0] + 1] += 1;
        for (1..n + 1) |i| starts[i] += starts[i - 1];
        const fill = try gpa.alloc(u32, n);
        defer gpa.free(fill);
        @memcpy(fill, starts[0..n]);
        const adj = try gpa.alloc(u32, edges.items.len);
        defer gpa.free(adj);
        for (edges.items) |e| {
            adj[fill[e[0]]] = e[1];
            fill[e[0]] += 1;
        }
        // In order, the values into a new arena:
        var next = std.heap.ArenaAllocator.init(gpa);
        errdefer next.deinit();
        const book: formula.Book = .{ .ctx = self, .value = cellValue, .used = usedOf, .now = now };
        var queue = std.ArrayList(u32).init(gpa);
        defer queue.deinit();
        for (0..n) |i| {
            if (indeg[i] == 0) try queue.append(@intCast(i));
        }
        const done = try gpa.alloc(bool, n);
        defer gpa.free(done);
        @memset(done, false);
        var qi: usize = 0;
        while (qi < queue.items.len) : (qi += 1) {
            const i = queue.items[qi];
            const f = fl.items[i];
            done[i] = true;
            if (f.cell.keepsCached()) {
                f.cell.value = f.cell.cached;
            } else if (f.cell.compiled) |comp| {
                f.cell.value = formula.eval(comp, book, next.allocator(), f.sheet, keyRow(f.k), keyCol(f.k));
            }
            for (adj[starts[i]..starts[i + 1]]) |j| {
                indeg[j] -= 1;
                if (indeg[j] == 0) try queue.append(j);
            }
        }
        self.cycles = 0;
        self.cycle_at = null;
        for (fl.items, 0..) |f, i| {
            if (done[i]) continue;
            f.cell.value = .{ .err = .ref };
            if (self.cycle_at == null) self.cycle_at = .{ .sheet = f.sheet, .row = keyRow(f.k), .col = keyCol(f.k) };
            self.cycles += 1;
        }
        self.calc.deinit();
        self.calc = next;
    }

    fn lowerBound(items: []const FCell, sheet: u32, k: u64) usize {
        var lo: usize = 0;
        var hi: usize = items.len;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            const m = items[mid];
            if (m.sheet < sheet or (m.sheet == sheet and m.k < k)) lo = mid + 1 else hi = mid;
        }
        return lo;
    }

    // EDITING

    pub fn cell(self: *Workbook, sheet: u32, row: u32, col: u32) ?*Cell {
        return self.sheets.items[sheet].get(row, col);
    }

    // A cell as given (undo, paste); null: none
    pub fn put(self: *Workbook, sheet: u32, row: u32, col: u32, c: ?Cell) Error!void {
        const s = &self.sheets.items[sheet];
        if (c) |x| {
            var y = x;
            y.raw = null;
            if (y.isEmpty() and y.style == 0) {
                _ = s.cells.remove(key(row, col));
            } else try s.cells.put(self.gpa, key(row, col), y);
            if (!y.isEmpty()) s.grow(row, col);
        } else _ = s.cells.remove(key(row, col));
        s.modified = true;
        self.dirty = true;
    }

    // What the user typed; an error message if it isn't taken
    pub fn setInput(self: *Workbook, sheet: u32, row: u32, col: u32, typed: []const u8) Error!?[]const u8 {
        const a = self.alloc();
        var c: Cell = .{};
        if (self.cell(sheet, row, col)) |old| c.style = old.style;
        if (typed.len > 1 and typed[0] == '=') {
            const src = try formula.withPrefixes(a, typed[1..], true);
            const f = try a.create(formula.Formula);
            f.* = formula.compile(a, src, self.names_(), sheet) catch |e| switch (e) {
                error.Syntax => return "The formula has an error",
                else => return error.OutOfMemory,
            };
            c.ftext = src;
            c.compiled = f;
            // a General cell: the format of the first date it reads
            // (=A1+2 a date too, as spreadsheets do):
            if (numfmt.isGeneral(self.fmtCode(c.style))) {
                for (f.deps) |d| {
                    const from = self.cell(d.sheet, d.r1, d.c1) orelse continue;
                    const code = self.fmtCode(from.style);
                    if (!numfmt.isDate(code)) continue;
                    c.style = try self.styleWithFormat(c.style, code);
                    try self.fitColumn(sheet, col, code);
                    break;
                }
            }
            // A function not calculated here shows #NAME?:
            if (f.unknown) {
                c.cached = .{ .err = .name };
                c.value = c.cached;
            }
        } else if (typed.len > 0 and typed[0] == '\'') {
            c.value = .{ .string = try a.dupe(u8, typed[1..]) };
        } else if (typed.len == 0) {
            c.value = .empty;
        } else if (formula.parseNumber(typed)) |n| {
            c.value = .{ .number = n };
        } else if (numfmt.parseTyped(typed)) |t| {
            // a date or a time (ISO's order): its serial, shown in its
            // format unless the cell has a date format already:
            const has_time_only = t.value < 1;
            c.value = .{ .number = if (self.date1904 and !has_time_only) t.value - 1462 else t.value };
            if (!numfmt.isDate(self.fmtCode(c.style))) c.style = try self.styleWithFormat(c.style, t.code);
            try self.fitColumn(sheet, col, self.fmtCode(c.style));
        } else if (std.ascii.eqlIgnoreCase(typed, "TRUE") or std.ascii.eqlIgnoreCase(typed, "FALSE")) {
            c.value = .{ .boolean = std.ascii.eqlIgnoreCase(typed, "TRUE") };
        } else if (formula.parseError(typed)) |e| {
            c.value = .{ .err = e };
        } else c.value = .{ .string = try a.dupe(u8, typed) };
        try self.put(sheet, row, col, c);
        return null;
    }

    // A column too narrow for a date's format made wide enough (as
    // spreadsheets do when one is typed), never narrower
    fn fitColumn(self: *Workbook, sheet: u32, col: u32, code: []const u8) Error!void {
        var b: [64]u8 = undefined;
        // a wide date's text in that format, its length:
        const need: f64 = @floatFromInt(numfmt.format(&b, 46000.75, code).len + 1);
        if (sheet >= self.sheets.items.len) return;
        if (self.sheets.items[sheet].colWidth(col) < need) try self.setColWidth(sheet, col, need);
    }

    // The cell's contents to edit:
    pub fn input(self: *Workbook, sheet: u32, row: u32, col: u32, buf: []u8) []const u8 {
        const c = self.cell(sheet, row, col) orelse return "";
        if (c.ftext) |f| {
            var tmp: [4096]u8 = undefined;
            var fba = std.heap.FixedBufferAllocator.init(&tmp);
            const plain = formula.withPrefixes(fba.allocator(), f, false) catch f;
            buf[0] = '=';
            const n = @min(plain.len, buf.len - 1);
            std.mem.copyForwards(u8, buf[1..][0..n], plain[0..n]);
            return buf[0 .. n + 1];
        }
        return switch (c.value) {
            .empty => "",
            .number => |n| blk: {
                // a date or time as it would be typed:
                const code = self.fmtCode(c.style);
                if (!numfmt.isDate(code) or n < 0) break :blk numfmt.general(buf, n, 255);
                const v = if (self.date1904 and n >= 1) n + 1462 else n;
                const secs = @mod(@round(v * 86400), 60) != 0;
                const iso = if (v < 1) (if (secs) numfmt.iso_time_s else numfmt.iso_time) else if (v == @floor(v)) numfmt.iso_date else if (secs) numfmt.iso_date_time_s else numfmt.iso_date_time;
                break :blk numfmt.format(buf, v, iso);
            },
            .string => |s| blk: {
                // Text that would read as a number keeps a quote:
                if (formula.parseNumber(s) != null or (s.len > 0 and s[0] == '=')) {
                    const k = @min(s.len, buf.len - 1);
                    buf[0] = '\'';
                    @memcpy(buf[1..][0..k], s[0..k]);
                    break :blk buf[0 .. k + 1];
                }
                break :blk s;
            },
            .boolean => |b| if (b) "TRUE" else "FALSE",
            .err => |e| formula.errorText(e),
        };
    }

    pub fn clear(self: *Workbook, sheet: u32, row: u32, col: u32) Error!void {
        const old = self.cell(sheet, row, col) orelse return;
        try self.put(sheet, row, col, .{ .style = old.style });
    }

    // A copy of the cell moved by dr, dc (its formula's relative
    // references with it):
    pub fn moved(self: *Workbook, c: Cell, dr: i64, dc: i64) Error!Cell {
        var y = c;
        y.raw = null;
        y.field = null;
        y.shared = false;
        if (c.ftext) |f| {
            y.ftext = try formula.moveRefs(self.alloc(), f, .{ .offset = .{ .dr = dr, .dc = dc } }, "", true);
            y.compiled = null;
            y.bad_formula = false;
            y.array = false;
        }
        return y;
    }

    pub fn setColWidth(self: *Workbook, sheet: u32, col: u32, width: f64) Error!void {
        const s = &self.sheets.items[sheet];
        const n = col + 1;
        var i: usize = 0;
        while (i < s.cols.items.len) : (i += 1) {
            const c = s.cols.items[i];
            if (n < c.min or n > c.max) continue;
            // Split the range around the column:
            if (c.max > n) try s.cols.insert(self.gpa, i + 1, .{ .min = n + 1, .max = c.max, .width = c.width, .hidden = c.hidden, .attrs = c.attrs });
            if (c.min < n) {
                s.cols.items[i].max = n - 1;
                try s.cols.insert(self.gpa, i + 1, .{ .min = n, .max = n, .width = width, .attrs = c.attrs });
            } else {
                s.cols.items[i] = .{ .min = n, .max = n, .width = width, .attrs = c.attrs };
            }
            s.layout = true;
            s.modified = true;
            self.dirty = true;
            return;
        }
        var at: usize = 0;
        while (at < s.cols.items.len and s.cols.items[at].min < n) at += 1;
        try s.cols.insert(self.gpa, at, .{ .min = n, .max = n, .width = width });
        s.layout = true;
        s.modified = true;
        self.dirty = true;
    }

    // ROWS AND COLUMNS

    // Rows (or columns) put in at at (n > 0) or taken out from at
    // (n < 0). Formulas everywhere and merged cells follow; defined
    // names, conditional formats, validations and charts don't
    pub fn insertDelete(self: *Workbook, sheet: u32, rows: bool, at: u32, n: i64) Error!void {
        const gpa = self.gpa;
        const a = self.alloc();
        const s = &self.sheets.items[sheet];
        if (s.fixed) return error.HasTables;
        const mv: formula.Move = if (rows) .{ .rows = .{ .at = at, .n = n } } else .{ .cols = .{ .at = at, .n = n } };
        const limit: u32 = if (rows) formula.max_rows else formula.max_cols;
        // The sheet's cells to their new places:
        var cells: std.AutoHashMapUnmanaged(u64, Cell) = .{};
        errdefer cells.deinit(gpa);
        var it = s.cells.iterator();
        while (it.next()) |e| {
            var r = keyRow(e.key_ptr.*);
            var c = keyCol(e.key_ptr.*);
            const p = if (rows) &r else &c;
            if (newIndex(p.*, at, n, limit)) |x| p.* = x else continue;
            var y = e.value_ptr.*;
            y.raw = null;
            try cells.put(gpa, key(r, c), y);
        }
        s.cells.deinit(gpa);
        s.cells = cells;
        if (rows) {
            var nr: std.AutoHashMapUnmanaged(u32, []const u8) = .{};
            var ri = s.rows.iterator();
            while (ri.next()) |e| {
                if (newIndex(e.key_ptr.*, at, n, limit)) |x| try nr.put(gpa, x, e.value_ptr.*);
            }
            s.rows.deinit(gpa);
            s.rows = nr;
        } else {
            var i: usize = 0;
            while (i < s.cols.items.len) {
                const c = &s.cols.items[i];
                var lo = c.min - 1;
                var hi = c.max - 1;
                if (!moveRange(&lo, &hi, at, n, limit)) {
                    _ = s.cols.orderedRemove(i);
                    continue;
                }
                c.min = lo + 1;
                c.max = hi + 1;
                i += 1;
            }
        }
        var mi: usize = 0;
        while (mi < s.merges.items.len) {
            const m = &s.merges.items[mi];
            const ok = if (rows) moveRange(&m.r1, &m.r2, at, n, limit) else moveRange(&m.c1, &m.c2, at, n, limit);
            if (!ok or (m.r1 == m.r2 and m.c1 == m.c2)) {
                _ = s.merges.orderedRemove(mi);
                continue;
            }
            mi += 1;
        }
        if (s.freeze_rows > 0 and rows) s.freeze_rows = newIndex(s.freeze_rows, at, n, limit) orelse at;
        if (s.freeze_cols > 0 and !rows) s.freeze_cols = newIndex(s.freeze_cols, at, n, limit) orelse at;
        s.recount();
        s.layout = true;
        s.modified = true;
        // Formulas on every sheet:
        const name = s.name;
        for (self.sheets.items, 0..) |*o, oi| {
            var fi = o.cells.iterator();
            while (fi.next()) |e| {
                const f = e.value_ptr.ftext orelse continue;
                const nf = try formula.moveRefs(a, f, mv, name, oi == sheet);
                if (std.mem.eql(u8, nf, f)) continue;
                e.value_ptr.ftext = nf;
                e.value_ptr.compiled = null;
                e.value_ptr.bad_formula = false;
                e.value_ptr.raw = null;
                o.modified = true;
            }
        }
        self.dirty = true;
    }

    // DISPLAY

    pub fn fmtCode(self: *const Workbook, style: u32) []const u8 {
        const id = if (style < self.xf_fmt.len) self.xf_fmt[style] else 0;
        if (self.fmts.get(id)) |c| return c;
        return numfmt.builtin(id) orelse "General";
    }

    // The cell as the grid shows it, at most width characters:
    pub fn shown(self: *const Workbook, c: *const Cell, buf: []u8, width: usize) Shown {
        const cached = c.keepsCached();
        return switch (c.value) {
            .empty => .{ .text = "", .alignment = .left, .cached = cached },
            .string => |s| .{ .text = s, .alignment = .left, .cached = cached },
            .boolean => |b| .{ .text = if (b) "TRUE" else "FALSE", .alignment = .center, .cached = cached },
            .err => |e| .{ .text = formula.errorText(e), .alignment = .center, .cached = cached },
            .number => |n| blk: {
                const code = self.fmtCode(c.style);
                var v = n;
                if (self.date1904 and numfmt.isDate(code)) v += 1462;
                const s = if (numfmt.isGeneral(code)) numfmt.general(buf, v, @max(width, 1)) else numfmt.format(buf, v, code);
                if (s.len > width and width > 0) {
                    const k = @min(width, buf.len);
                    @memset(buf[0..k], '#');
                    break :blk .{ .text = buf[0..k], .alignment = .right, .cached = cached };
                }
                break :blk .{ .text = s, .alignment = .right, .cached = cached };
            },
        };
    }

    // SAVING

    // CSV of one sheet: the values, formulas' results
    pub fn saveCsv(self: *Workbook, gpa: Allocator, sheet: u32, delim_in: u8) Error![]u8 {
        const delim = if (delim_in != 0) delim_in else ',';
        var out = List.init(gpa);
        errdefer out.deinit();
        const s = &self.sheets.items[sheet];
        const eol = if (self.crlf) "\r\n" else "\n";
        for (0..s.n_rows) |r| {
            var last: u32 = 0;
            for (0..s.n_cols) |c| {
                if (s.get(@intCast(r), @intCast(c))) |x| if (!x.isEmpty()) {
                    last = @intCast(c + 1);
                };
            }
            for (0..last) |c| {
                if (c > 0) try out.append(delim);
                const x = s.get(@intCast(r), @intCast(c)) orelse continue;
                if (x.field) |f| {
                    try csv.writeField(&out, f, delim);
                    continue;
                }
                var b: [64]u8 = undefined;
                const t: []const u8 = switch (x.value) {
                    .empty => "",
                    .number => |n| numfmt.general(&b, n, 255),
                    .string => |str| str,
                    .boolean => |v| if (v) "TRUE" else "FALSE",
                    .err => |e| formula.errorText(e),
                };
                try csv.writeField(&out, t, delim);
            }
            try out.appendSlice(eol);
        }
        return out.toOwnedSlice();
    }

    // The workbook as a .xlsx file, in gpa's memory
    pub fn save(self: *Workbook, gpa: Allocator) Error![]u8 {
        if (!self.has_pkg) try self.skeleton();
        // Formulas whose values changed get them written:
        if (self.dirty) {
            for (self.sheets.items) |*s| {
                var it = s.cells.iterator();
                while (it.next()) |e| {
                    const c = e.value_ptr;
                    if (c.ftext == null or c.keepsCached()) continue;
                    if (!c.value.eql(c.cached)) {
                        c.raw = null;
                        s.modified = true;
                    }
                }
            }
        }
        var any = false;
        for (self.sheets.items) |*s| {
            if (!s.modified) continue;
            any = true;
            const x = try self.sheetXml(s);
            try self.pkg.put(s.part, x);
        }
        if (any) try self.touchWorkbook();
        if (self.new_xfs.items.len > 0) try self.addStyles();
        const bytes = try self.pkg.write(gpa);
        // What is written is the file's now:
        for (self.sheets.items) |*s| {
            if (s.modified) {
                s.src = (try self.pkg.read(s.part)).?;
                s.data = null;
                s.dim = null;
                s.merge_el = null;
                s.cols_el = null;
                try self.parseSheet(s, false);
                s.modified = false;
                s.layout = false;
            }
            var it = s.cells.iterator();
            while (it.next()) |e| {
                const c = e.value_ptr;
                if (c.ftext != null and !c.keepsCached()) c.cached = try copyValue(self.alloc(), c.value);
                // Cells are written anew from now on:
                c.raw = null;
            }
        }
        // Written cells keep their XML from the new part:
        for (self.sheets.items) |*s| try self.reattachRaw(s);
        self.dirty = false;
        return bytes;
    }

    // The raw XML of each cell from the sheet's part as written:
    fn reattachRaw(self: *Workbook, s: *Sheet) Error!void {
        _ = self;
        const d = s.data orelse return;
        var r = xml.Reader.init(s.src[d.start..d.end]);
        var row: u32 = 0;
        var col: u32 = 0;
        while (true) {
            const t = r.next() catch return;
            if (t.kind == .eof) break;
            if (t.kind != .start) continue;
            if (s.ns.is(t.name, "row")) {
                if (xml.attr(t.attrs, "r")) |v| row = (std.fmt.parseInt(u32, v, 10) catch 1) -| 1;
                continue;
            }
            if (!s.ns.is(t.name, "c")) continue;
            if (xml.attr(t.attrs, "r")) |v| if (formula.parseCell(v)) |p| {
                row = p.row;
                col = p.col;
            };
            const e = r.skip(t) catch return;
            const c = s.cells.getPtr(key(row, col)) orelse continue;
            if (c.shared) continue;
            c.raw = s.src[d.start + t.start .. d.start + e.end];
        }
    }

    fn sheetXml(self: *Workbook, s: *Sheet) Error![]const u8 {
        const a = self.alloc();
        const Rep = struct { start: usize, end: usize, with: []const u8 };
        var reps = std.ArrayList(Rep).init(a);
        const data = s.data orelse return error.BadXml;
        try reps.append(.{ .start = data.start, .end = data.end, .with = try self.sheetData(s) });
        if (s.dim) |d| {
            var b: [64]u8 = undefined;
            var e: [32]u8 = undefined;
            const ref = if (s.n_rows == 0) "A1" else std.fmt.bufPrint(&b, "A1:{s}", .{formula.cellName(&e, s.n_rows - 1, s.n_cols -| 1)}) catch "A1";
            try reps.append(.{ .start = d.start, .end = d.end, .with = try std.fmt.allocPrint(a, "<{s}dimension ref=\"{s}\"/>", .{ pfx(s.ns, a), ref }) });
        }
        if (s.layout) {
            const cols = try self.colsXml(s);
            if (s.cols_el) |c| {
                try reps.append(.{ .start = c.start, .end = c.end, .with = cols });
            } else if (cols.len > 0) {
                try reps.append(.{ .start = data.start, .end = data.start, .with = cols });
            }
            if (s.merge_el) |m| try reps.append(.{ .start = m.start, .end = m.end, .with = try self.mergesXml(s) });
        }
        std.sort.insertion(Rep, reps.items, {}, struct {
            fn lt(_: void, x: Rep, y: Rep) bool {
                return x.start < y.start or (x.start == y.start and x.end < y.end);
            }
        }.lt);
        var out = List.init(a);
        var at: usize = 0;
        for (reps.items) |r| {
            try out.appendSlice(s.src[at..r.start]);
            try out.appendSlice(r.with);
            at = r.end;
        }
        try out.appendSlice(s.src[at..]);
        return out.items;
    }

    fn colsXml(self: *Workbook, s: *Sheet) Error![]const u8 {
        if (s.cols.items.len == 0) return "";
        const a = self.alloc();
        const p = pfx(s.ns, a);
        var out = List.init(a);
        try out.writer().print("<{s}cols>", .{p});
        for (s.cols.items) |c| {
            var wb: [32]u8 = undefined;
            const w = std.fmt.bufPrint(&wb, "{d}", .{@round(c.width * 1e6) / 1e6}) catch "8.43";
            try out.writer().print("<{s}col min=\"{d}\" max=\"{d}\" width=\"{s}\" customWidth=\"1\"{s}/>", .{ p, c.min, c.max, w, c.attrs });
        }
        try out.writer().print("</{s}cols>", .{p});
        return out.items;
    }

    fn mergesXml(self: *Workbook, s: *Sheet) Error![]const u8 {
        if (s.merges.items.len == 0) return "";
        const a = self.alloc();
        const p = pfx(s.ns, a);
        var out = List.init(a);
        try out.writer().print("<{s}mergeCells count=\"{d}\">", .{ p, s.merges.items.len });
        for (s.merges.items) |m| {
            var b1: [16]u8 = undefined;
            var b2: [16]u8 = undefined;
            try out.writer().print("<{s}mergeCell ref=\"{s}:{s}\"/>", .{ p, formula.cellName(&b1, m.r1, m.c1), formula.cellName(&b2, m.r2, m.c2) });
        }
        try out.writer().print("</{s}mergeCells>", .{p});
        return out.items;
    }

    fn sheetData(self: *Workbook, s: *Sheet) Error![]const u8 {
        const a = self.alloc();
        const gpa = self.gpa;
        const p = pfx(s.ns, a);
        var keys = std.ArrayList(u64).init(gpa);
        defer keys.deinit();
        var it = s.cells.iterator();
        while (it.next()) |e| try keys.append(e.key_ptr.*);
        var ri = s.rows.iterator();
        // Rows with attributes and no cells, as column 16383+1:
        while (ri.next()) |e| try keys.append(key(e.key_ptr.*, 0x3FFF));
        std.sort.pdq(u64, keys.items, {}, std.sort.asc(u64));
        var out = List.init(a);
        try out.writer().print("<{s}sheetData>", .{p});
        var cur: ?u32 = null;
        for (keys.items) |k| {
            const r = keyRow(k);
            if (cur != r) {
                if (cur != null) try out.writer().print("</{s}row>", .{p});
                try out.writer().print("<{s}row r=\"{d}\"{s}>", .{ p, r + 1, s.rows.get(r) orelse "" });
                cur = r;
            }
            if (keyCol(k) == 0x3FFF) continue;
            const c = s.cells.getPtr(k).?;
            if (c.raw) |raw| if (!c.shared) {
                try out.appendSlice(raw);
                continue;
            };
            try self.cellXml(&out, p, c, r, keyCol(k));
        }
        if (cur != null) try out.writer().print("</{s}row>", .{p});
        try out.writer().print("</{s}sheetData>", .{p});
        return out.items;
    }

    fn cellXml(self: *Workbook, out: *List, p: []const u8, c: *const Cell, row: u32, col: u32) Error!void {
        _ = self;
        var nb: [16]u8 = undefined;
        const name = formula.cellName(&nb, row, col);
        try out.writer().print("<{s}c r=\"{s}\"", .{ p, name });
        if (c.style != 0) try out.writer().print(" s=\"{d}\"", .{c.style});
        const v = c.value;
        if (c.ftext) |f| {
            switch (v) {
                .string => try out.appendSlice(" t=\"str\""),
                .boolean => try out.appendSlice(" t=\"b\""),
                .err => try out.appendSlice(" t=\"e\""),
                else => {},
            }
            try out.writer().print("><{s}f>", .{p});
            try xml.escapeText(out, f);
            try out.writer().print("</{s}f>", .{p});
            try valueXml(out, p, v);
            try out.writer().print("</{s}c>", .{p});
            return;
        }
        switch (v) {
            .empty => {
                try out.appendSlice("/>");
                return;
            },
            .string => |s| {
                try out.writer().print(" t=\"inlineStr\"><{s}is><{s}t", .{ p, p });
                if (s.len > 0 and (s[0] == ' ' or s[s.len - 1] == ' ' or std.mem.indexOfAny(u8, s, "\n\t") != null)) try out.appendSlice(" xml:space=\"preserve\"");
                try out.append('>');
                try xml.escapeText(out, s);
                try out.writer().print("</{s}t></{s}is></{s}c>", .{ p, p, p });
                return;
            },
            .boolean => try out.appendSlice(" t=\"b\""),
            .err => try out.appendSlice(" t=\"e\""),
            .number => {},
        }
        try out.append('>');
        try valueXml(out, p, v);
        try out.writer().print("</{s}c>", .{p});
    }

    fn valueXml(out: *List, p: []const u8, v: Value) Error!void {
        switch (v) {
            .empty => {},
            .number => |n| {
                var b: [64]u8 = undefined;
                try out.writer().print("<{s}v>{s}</{s}v>", .{ p, numberText(&b, n), p });
            },
            .string => |s| {
                try out.writer().print("<{s}v>", .{p});
                try xml.escapeText(out, s);
                try out.writer().print("</{s}v>", .{p});
            },
            .boolean => |b| try out.writer().print("<{s}v>{d}</{s}v>", .{ p, @intFromBool(b), p }),
            .err => |e| try out.writer().print("<{s}v>{s}</{s}v>", .{ p, formula.errorText(e), p }),
        }
    }

    // workbook.xml: calculated in full when opened; the
    // calculation chain goes (it lists formula cells)
    fn touchWorkbook(self: *Workbook) Error!void {
        const a = self.alloc();
        const src = (try self.pkg.read(self.wb_part)) orelse return error.NotWorkbook;
        var r = xml.Reader.init(src);
        var out = List.init(a);
        var prefix: []const u8 = "";
        var insert_at: ?usize = null;
        var done = false;
        while (true) {
            const t = try r.next();
            if (t.kind == .eof) break;
            const l = xml.localName(t.name);
            if (t.kind == .start and std.mem.eql(u8, l, "workbook")) {
                const pf = xml.prefixFor(t.attrs, s_uri) orelse xml.prefixFor(t.attrs, s_uri_strict) orelse "";
                prefix = if (pf.len > 0) try std.fmt.allocPrint(a, "{s}:", .{pf}) else "";
            }
            if (t.kind == .start and std.mem.eql(u8, l, "calcPr")) {
                try out.appendSlice(src[0..t.start]);
                try out.append('<');
                try out.appendSlice(t.name);
                try xml.setAttr(&out, t.attrs, "fullCalcOnLoad", "1");
                try out.appendSlice(if (t.empty) "/>" else ">");
                try out.appendSlice(src[t.end..]);
                done = true;
                break;
            }
            const after = [_][]const u8{ "oleSize", "customWorkbookViews", "pivotCaches", "smartTagPr", "smartTagTypes", "webPublishing", "fileRecoveryPr", "webPublishObjects", "extLst" };
            if (t.kind == .start and insert_at == null) {
                for (after) |x| {
                    if (std.mem.eql(u8, l, x)) insert_at = t.start;
                }
            }
            if (t.kind == .end and std.mem.eql(u8, l, "workbook") and insert_at == null) insert_at = t.start;
        }
        if (!done) {
            const at = insert_at orelse return error.BadXml;
            try out.appendSlice(src[0..at]);
            try out.writer().print("<{s}calcPr fullCalcOnLoad=\"1\"/>", .{prefix});
            try out.appendSlice(src[at..]);
        }
        try self.pkg.put(self.wb_part, out.items);
        var nb: [512]u8 = undefined;
        const rels_text = (try self.pkg.read(package.relsName(&nb, self.wb_part))) orelse return;
        const rels = package.parseRels(a, rels_text) catch return;
        if (package.relOfType(rels, "/calcChain")) |rel| {
            var b: [512]u8 = undefined;
            const part = try a.dupe(u8, package.resolve(&b, self.wb_part, rel.target));
            self.pkg.remove(part);
            try package.removeRel(&self.pkg, self.wb_part, rel.target);
            try package.removeOverride(&self.pkg, part);
        }
    }

    // The formats and cell formats made here into the styles part
    fn addStyles(self: *Workbook) Error!void {
        const a = self.alloc();
        if (self.styles_part.len == 0) self.styles_part = "xl/styles.xml";
        const src = (try self.pkg.read(self.styles_part)) orelse return;
        // the styles' prefix ("x:" in some files), from <...cellXfs:
        const at = std.mem.indexOf(u8, src, "cellXfs") orelse return;
        const lt = std.mem.lastIndexOfScalar(u8, src[0..at], '<') orelse return;
        const prefix = src[lt + 1 .. at];
        var out = List.init(a);
        var rest = src;
        // number formats: into <numFmts>, else a new one first in
        // the style sheet:
        if (self.new_fmts.items.len > 0) {
            var fb = List.init(a);
            for (self.new_fmts.items) |f| {
                try fb.writer().print("<{s}numFmt numFmtId=\"{d}\" formatCode=\"", .{ prefix, f.id });
                try xml.escapeAttr(&fb, f.code);
                try fb.appendSlice("\"/>");
            }
            var tag_b: [64]u8 = undefined;
            const close = std.fmt.bufPrint(&tag_b, "</{s}numFmts>", .{prefix}) catch return;
            if (std.mem.indexOf(u8, rest, close)) |ci| {
                var ob: [64]u8 = undefined;
                const start_tag = std.fmt.bufPrint(&ob, "<{s}numFmts", .{prefix}) catch return;
                const oi = std.mem.indexOf(u8, rest, start_tag) orelse return;
                try copyCounted(&out, rest[0..ci], oi, self.new_fmts.items.len);
                try out.appendSlice(fb.items);
                rest = rest[ci..];
            } else {
                var sb: [64]u8 = undefined;
                const root = std.fmt.bufPrint(&sb, "<{s}styleSheet", .{prefix}) catch return;
                const ri = std.mem.indexOf(u8, rest, root) orelse return;
                const gt = std.mem.indexOfScalarPos(u8, rest, ri, '>') orelse return;
                try out.appendSlice(rest[0 .. gt + 1]);
                try out.writer().print("<{s}numFmts count=\"{d}\">", .{ prefix, self.new_fmts.items.len });
                try out.appendSlice(fb.items);
                try out.writer().print("</{s}numFmts>", .{prefix});
                rest = rest[gt + 1 ..];
            }
        }
        // the cell formats at the end of <cellXfs>:
        var cb: [64]u8 = undefined;
        const close = std.fmt.bufPrint(&cb, "</{s}cellXfs>", .{prefix}) catch return;
        const ci = std.mem.indexOf(u8, rest, close) orelse return;
        var ob: [64]u8 = undefined;
        const xfs_tag = std.fmt.bufPrint(&ob, "<{s}cellXfs", .{prefix}) catch return;
        const oi = std.mem.indexOf(u8, rest, xfs_tag) orelse return;
        try copyCounted(&out, rest[0..ci], oi, self.new_xfs.items.len);
        for (self.new_xfs.items) |x| {
            // the file's prefix on the element:
            if (prefix.len > 0 and std.mem.startsWith(u8, x, "<xf")) {
                try out.writer().print("<{s}xf{s}", .{ prefix, x[3..] });
            } else try out.appendSlice(x);
        }
        try out.appendSlice(rest[ci..]);
        try self.pkg.put(self.styles_part, out.items);
        self.new_fmts.clearRetainingCapacity();
        self.new_xfs.clearRetainingCapacity();
    }

    // A package for a workbook made here or from CSV:
    fn skeleton(self: *Workbook) Error!void {
        const a = self.alloc();
        var types = List.init(a);
        try types.appendSlice(
            "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" ++
                "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>" ++
                "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>" ++
                "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>",
        );
        var wbx = List.init(a);
        try wbx.appendSlice("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<workbook xmlns=\"" ++ s_uri ++ "\" xmlns:r=\"" ++ rel_uri ++ "\"><sheets>");
        var rels = List.init(a);
        try rels.appendSlice("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" ++
            "<Relationship Id=\"rId1\" Type=\"" ++ rel_uri ++ "/styles\" Target=\"styles.xml\"/>");
        for (self.sheets.items, 0..) |*s, i| {
            s.part = try std.fmt.allocPrint(a, "xl/worksheets/sheet{d}.xml", .{i + 1});
            try types.writer().print("<Override PartName=\"/{s}\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>", .{s.part});
            try wbx.appendSlice("<sheet name=\"");
            try xml.escapeAttr(&wbx, s.name);
            try wbx.writer().print("\" sheetId=\"{d}\" r:id=\"rId{d}\"/>", .{ i + 1, i + 2 });
            try rels.writer().print("<Relationship Id=\"rId{d}\" Type=\"" ++ rel_uri ++ "/worksheet\" Target=\"worksheets/sheet{d}.xml\"/>", .{ i + 2, i + 1 });
            s.src = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<worksheet xmlns=\"" ++ s_uri ++ "\" xmlns:r=\"" ++ rel_uri ++ "\"><dimension ref=\"A1\"/><sheetData/></worksheet>";
            s.ns = .{ .prefix = "" };
            try self.parseSheet(s, false);
            s.modified = true;
            s.layout = true;
        }
        try types.appendSlice("</Types>");
        try wbx.appendSlice("</sheets><calcPr fullCalcOnLoad=\"1\"/></workbook>");
        try rels.appendSlice("</Relationships>");
        try self.pkg.put("[Content_Types].xml", types.items);
        try self.pkg.put("_rels/.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" ++
            "<Relationship Id=\"rId1\" Type=\"" ++ rel_uri ++ "/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>");
        try self.pkg.put("xl/workbook.xml", wbx.items);
        try self.pkg.put("xl/_rels/workbook.xml.rels", rels.items);
        try self.pkg.put("xl/styles.xml", blank_styles);
        for (self.sheets.items) |s| try self.pkg.put(s.part, s.src);
        self.wb_part = "xl/workbook.xml";
        self.has_pkg = true;
        for (self.sheets.items) |*s| {
            var it = s.cells.iterator();
            while (it.next()) |e| e.value_ptr.raw = null;
        }
    }
};

const default_xf = "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>";

const blank_styles =
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<styleSheet xmlns=\"" ++ s_uri ++ "\">" ++
    "<fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts>" ++
    "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>" ++
    "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>" ++
    "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>" ++
    "<cellXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/></cellXfs>" ++
    "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles>" ++
    "</styleSheet>";

// part copied, the count="N" of the start tag at open (in part) made
// N + more
fn copyCounted(out: *List, part: []const u8, open: usize, more: usize) Error!void {
    const gt = std.mem.indexOfScalarPos(u8, part, open, '>') orelse return out.appendSlice(part);
    const tag = part[open..gt];
    const ci = std.mem.indexOf(u8, tag, "count=\"") orelse {
        try out.appendSlice(part);
        return;
    };
    const vs = open + ci + 7;
    const ve = std.mem.indexOfScalarPos(u8, part, vs, '"') orelse return out.appendSlice(part);
    const n = std.fmt.parseInt(usize, part[vs..ve], 10) catch 0;
    try out.appendSlice(part[0..vs]);
    try out.writer().print("{d}", .{n + more});
    try out.appendSlice(part[ve..]);
}

// An <xf ...> with numFmtId set to id and applyNumberFormat="1"
fn withNumFmt(a: Allocator, raw: []const u8, id: u32) Error![]const u8 {
    var out = List.init(a);
    const gt = std.mem.indexOfScalar(u8, raw, '>') orelse return error.BadXml;
    const end = if (gt > 0 and raw[gt - 1] == '/') gt - 1 else gt;
    var tag = raw[0..end];
    // the start tag's attributes but numFmtId and applyNumberFormat:
    const name_end = std.mem.indexOfAny(u8, tag, " \t\r\n") orelse tag.len;
    try out.appendSlice(tag[0..name_end]);
    try out.writer().print(" numFmtId=\"{d}\" applyNumberFormat=\"1\"", .{id});
    const attrs = tag[name_end..];
    var it = xml.attrs(attrs);
    while (it.next()) |at| {
        const l = xml.localName(at.name);
        if (std.mem.eql(u8, l, "numFmtId") or std.mem.eql(u8, l, "applyNumberFormat")) continue;
        try out.append(' ');
        try out.appendSlice(attrs[at.start..at.end]);
    }
    tag = raw[end..];
    try out.appendSlice(tag);
    return out.items;
}

fn pfx(ns: xml.Ns, a: Allocator) []const u8 {
    if (ns.prefix.len == 0) return "";
    return std.fmt.allocPrint(a, "{s}:", .{ns.prefix}) catch "";
}

// Shortest digits that read back the same:
fn numberText(buf: []u8, n: f64) []const u8 {
    const a = @abs(n);
    if (a != 0 and (a >= 1e21 or a < 1e-7)) {
        return std.fmt.bufPrint(buf, "{e}", .{n}) catch "0";
    }
    return std.fmt.bufPrint(buf, "{d}", .{n}) catch "0";
}

fn copyValue(a: Allocator, v: Value) !Value {
    return switch (v) {
        .string => |s| .{ .string = try a.dupe(u8, s) },
        else => v,
    };
}

// Index after rows at.. put in (n > 0) or taken out; null: gone
fn newIndex(i: u32, at: u32, n: i64, limit: u32) ?u32 {
    if (i < at) return i;
    if (n > 0) {
        const x = @as(u64, i) + @as(u64, @intCast(n));
        return if (x < limit) @intCast(x) else null;
    }
    const k: u32 = @intCast(-n);
    if (i < at + k) return null;
    return i - k;
}

fn moveRange(lo: *u32, hi: *u32, at: u32, n: i64, limit: u32) bool {
    if (n > 0) {
        if (lo.* >= at) lo.* = @min(lo.* + @as(u32, @intCast(n)), limit - 1);
        if (hi.* >= at) hi.* = @min(hi.* + @as(u32, @intCast(n)), limit - 1);
        return true;
    }
    const k: u32 = @intCast(-n);
    const end = at + k;
    if (lo.* >= at and hi.* < end) return false;
    const nl = if (lo.* < at) lo.* else if (lo.* >= end) lo.* - k else at;
    const nh = if (hi.* < at) hi.* else if (hi.* >= end) hi.* - k else at -| 1;
    lo.* = nl;
    hi.* = @max(nh, nl);
    return true;
}

pub fn parseArea(s: []const u8) ?Area {
    const colon = std.mem.indexOfScalar(u8, s, ':');
    const a = formula.parseCell(if (colon) |c| s[0..c] else s) orelse return null;
    const b = if (colon) |c| formula.parseCell(s[c + 1 ..]) orelse return null else a;
    return .{ .sheet = 0, .r1 = @min(a.row, b.row), .c1 = @min(a.col, b.col), .r2 = @max(a.row, b.row), .c2 = @max(a.col, b.col) };
}

fn rowAttrs(a: Allocator, raw: []const u8) ![]const u8 {
    var out = List.init(a);
    var it = xml.attrs(raw);
    while (it.next()) |at| {
        if (std.mem.eql(u8, at.name, "r") or std.mem.eql(u8, at.name, "spans")) continue;
        try out.append(' ');
        try out.appendSlice(raw[at.start..at.end]);
    }
    return out.items;
}

// An element's text (entities still in), the reader after its end:
fn elementText(r: *xml.Reader, t: xml.Token) ![]const u8 {
    if (t.empty) return "";
    var body: []const u8 = "";
    while (true) {
        const n = try r.next();
        switch (n.kind) {
            .text, .cdata => if (body.len == 0) {
                body = n.text;
            },
            .start => _ = try r.skip(n),
            .end => return body,
            .eof => return error.BadXml,
            else => {},
        }
    }
}

// The t elements of a string item, runs flattened, phonetic
// hints left out; the reader after the item's end
fn richText(r: *xml.Reader, out: *List) !void {
    var depth: usize = 1;
    var in_t = false;
    var skip_depth: ?usize = null;
    while (depth > 0) {
        const t = try r.next();
        switch (t.kind) {
            .start => {
                const l = xml.localName(t.name);
                if (t.empty) continue;
                depth += 1;
                if (skip_depth == null and std.mem.eql(u8, l, "rPh")) skip_depth = depth;
                in_t = std.mem.eql(u8, l, "t") and skip_depth == null;
            },
            .end => {
                if (skip_depth == depth) skip_depth = null;
                depth -= 1;
                in_t = false;
            },
            .text => if (in_t) try xml.decode(out, t.text),
            .cdata => if (in_t) try out.appendSlice(t.text),
            .eof => return error.BadXml,
            else => {},
        }
    }
}

// _xHHHH_ escapes of the format's strings:
fn decodeEscapes(a: Allocator, s: []const u8) ![]const u8 {
    if (std.mem.indexOf(u8, s, "_x") == null) return a.dupe(u8, s);
    var out = List.init(a);
    var i: usize = 0;
    while (i < s.len) {
        if (i + 7 <= s.len and s[i] == '_' and s[i + 1] == 'x' and s[i + 6] == '_') {
            if (std.fmt.parseInt(u21, s[i + 2 .. i + 6], 16)) |cp| {
                var b: [4]u8 = undefined;
                try out.appendSlice(text.encode(cp, &b));
                i += 7;
                continue;
            } else |_| {}
        }
        try out.append(s[i]);
        i += 1;
    }
    return out.items;
}

// TESTS

const test_sheet =
    "<?xml version=\"1.0\"?><worksheet xmlns=\"" ++ s_uri ++ "\"><dimension ref=\"A1:C3\"/><sheetFormatPr defaultRowHeight=\"15\"/>" ++
    "<cols><col min=\"1\" max=\"2\" width=\"12\" customWidth=\"1\"/></cols><sheetData>" ++
    "<row r=\"1\" spans=\"1:3\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"B1\" s=\"1\"><v>2</v></c><c r=\"C1\"><f>B1*2</f><v>4</v></c></row>" ++
    "<row r=\"2\" ht=\"20\" customHeight=\"1\"><c r=\"A2\"><v>3</v></c><c r=\"B2\"><f t=\"shared\" ref=\"B2:B3\" si=\"0\">A2+1</f><v>4</v></c></row>" ++
    "<row r=\"3\"><c r=\"A3\"><v>5</v></c><c r=\"B3\"><f t=\"shared\" si=\"0\"/><v>6</v></c><c r=\"C3\"><f>FOO(1)</f><v>42</v></c></row>" ++
    "</sheetData><mergeCells count=\"1\"><mergeCell ref=\"A5:B5\"/></mergeCells></worksheet>";

fn testWorkbook(gpa: Allocator) !*Workbook {
    const wb = try Workbook.new(gpa);
    errdefer wb.destroy();
    try wb.skeleton();
    try wb.pkg.put("xl/worksheets/sheet1.xml", test_sheet);
    try wb.pkg.put("xl/sharedStrings.xml", "<sst><si><r><t>Hel</t></r><r><t>lo</t></r><rPh><t>x</t></rPh></si></sst>");
    const bytes = try wb.pkg.write(gpa);
    defer gpa.free(bytes);
    wb.destroy();
    // A package of its own, read back:
    var p = try Package.open(gpa, bytes);
    defer p.deinit();
    try package.addOverride(&p, "xl/sharedStrings.xml", "application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml");
    _ = try package.addRel(&p, "xl/workbook.xml", rel_uri ++ "/sharedStrings", "sharedStrings.xml");
    return Workbook.open(gpa, try p.write(gpa));
}

test "read, calculate, save" {
    const gpa = std.testing.allocator;
    const wb = try testWorkbook(gpa);
    defer wb.destroy();
    const s = &wb.sheets.items[0];
    try std.testing.expectEqualStrings("Hello", s.get(0, 0).?.value.string);
    try std.testing.expectEqualStrings("A3+1", s.get(2, 1).?.ftext.?);
    try std.testing.expectEqual(@as(f64, 12), s.colWidth(1));
    try std.testing.expectEqual(@as(usize, 1), s.merges.items.len);
    try wb.recalc(0);
    try std.testing.expectEqual(@as(f64, 6), s.get(2, 1).?.value.number);
    try std.testing.expectEqual(@as(f64, 42), s.get(2, 2).?.value.number);
    try std.testing.expect(s.get(2, 2).?.keepsCached());
    // An edit, a cycle:
    _ = try wb.setInput(0, 1, 0, "10");
    _ = try wb.setInput(0, 3, 0, "=A5");
    _ = try wb.setInput(0, 4, 0, "=A4");
    try wb.recalc(0);
    try std.testing.expectEqual(@as(f64, 11), s.get(1, 1).?.value.number);
    try std.testing.expectEqual(@as(u32, 2), wb.cycles);
    try std.testing.expect((try wb.setInput(0, 6, 0, "=1+")) != null);
    _ = try wb.setInput(0, 3, 0, "");
    _ = try wb.setInput(0, 4, 0, "=CONCAT(A1,\"!\")");
    try wb.recalc(0);
    const out = try wb.save(gpa);
    defer gpa.free(out);
    var p = try Package.open(gpa, out);
    defer p.deinit();
    const sx = (try p.read("xl/worksheets/sheet1.xml")).?;
    try std.testing.expect(std.mem.indexOf(u8, sx, "<c r=\"A1\" t=\"s\"><v>0</v></c>") != null);
    try std.testing.expect(std.mem.indexOf(u8, sx, "<c r=\"B2\"><f>A2+1</f><v>11</v></c>") != null);
    try std.testing.expect(std.mem.indexOf(u8, sx, "<row r=\"2\" ht=\"20\" customHeight=\"1\">") != null);
    try std.testing.expect(std.mem.indexOf(u8, sx, "<c r=\"A5\" t=\"str\"><f>_xlfn.CONCAT(A1,\"!\")</f><v>Hello!</v></c>") != null);
    try std.testing.expect(std.mem.indexOf(u8, sx, "<c r=\"C3\"><f>FOO(1)</f><v>42</v></c>") != null);
    try std.testing.expect(std.mem.indexOf(u8, sx, "<dimension ref=\"A1:C5\"/>") != null);
    const wx = (try p.read("xl/workbook.xml")).?;
    try std.testing.expect(std.mem.indexOf(u8, wx, "fullCalcOnLoad=\"1\"") != null);
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("=CONCAT(A1,\"!\")", wb.input(0, 4, 0, &buf));
}

test "insert and delete rows" {
    const gpa = std.testing.allocator;
    const wb = try testWorkbook(gpa);
    defer wb.destroy();
    const s = &wb.sheets.items[0];
    try wb.insertDelete(0, true, 1, 2);
    try std.testing.expectEqualStrings("A5+1", s.get(4, 1).?.ftext.?);
    try std.testing.expectEqualStrings("B1*2", s.get(0, 2).?.ftext.?);
    try std.testing.expectEqual(@as(u32, 6), s.merges.items[0].r1);
    try std.testing.expectEqualStrings(" ht=\"20\" customHeight=\"1\"", s.rows.get(3).?);
    try wb.insertDelete(0, false, 0, -1);
    try std.testing.expectEqualStrings("A1*2", s.get(0, 1).?.ftext.?);
    try std.testing.expectEqualStrings("#REF!+1", s.get(4, 0).?.ftext.?);
    try wb.recalc(0);
    try std.testing.expectEqual(formula.ErrorCode.ref, s.get(4, 0).?.value.err);
    try wb.setColWidth(0, 3, 20);
    const out = try wb.save(gpa);
    defer gpa.free(out);
    var p = try Package.open(gpa, out);
    defer p.deinit();
    const sx = (try p.read("xl/worksheets/sheet1.xml")).?;
    try std.testing.expect(std.mem.indexOf(u8, sx, "<col min=\"4\" max=\"4\" width=\"20\" customWidth=\"1\"/>") != null);
    try std.testing.expect(std.mem.indexOf(u8, sx, "<mergeCell ref=\"A7:A7\"/>") == null);
}

test "csv" {
    const gpa = std.testing.allocator;
    const wb = try Workbook.fromCsv(gpa, "a;b\r\n1;\"x;y\"\r\n2,5;3\r\n", "t");
    defer wb.destroy();
    const s = &wb.sheets.items[0];
    try std.testing.expectEqual(@as(u8, ';'), wb.delim);
    try std.testing.expectEqual(@as(f64, 1), s.get(1, 0).?.value.number);
    try std.testing.expectEqualStrings("x;y", s.get(1, 1).?.value.string);
    _ = try wb.setInput(0, 3, 0, "=A2+B3");
    try wb.recalc(0);
    const out = try wb.saveCsv(gpa, 0, wb.delim);
    defer gpa.free(out);
    try std.testing.expectEqualStrings("a;b\r\n1;\"x;y\"\r\n2,5;3\r\n4\r\n", out);
    const back = try Workbook.open(gpa, try wb.save(gpa));
    defer back.destroy();
    try back.recalc(0);
    try std.testing.expectEqual(@as(f64, 4), back.sheets.items[0].get(3, 0).?.value.number);
}

test "typed dates, a formula on one, saved and read back" {
    const gpa = std.testing.allocator;
    for ([_]bool{ false, true }) |from_file| {
        const wb = if (from_file) try testWorkbook(gpa) else try Workbook.new(gpa);
        var keep = true;
        defer if (keep) wb.destroy();
        var b: [64]u8 = undefined;
        _ = try wb.setInput(0, 10, 0, "2026-1-1");
        _ = try wb.setInput(0, 10, 1, "=A11+2");
        _ = try wb.setInput(0, 10, 2, "2026-01-01 14:30");
        _ = try wb.setInput(0, 10, 3, "14:30");
        _ = try wb.setInput(0, 10, 4, "2026-2-30"); // no such day: text
        try wb.recalc(0);
        const s = &wb.sheets.items[0];
        try std.testing.expectEqualStrings("2026-01-01", wb.shown(s.get(10, 0).?, &b, 20).text);
        try std.testing.expectEqualStrings("2026-01-03", wb.shown(s.get(10, 1).?, &b, 20).text);
        try std.testing.expectEqualStrings("2026-01-01 14:30", wb.shown(s.get(10, 2).?, &b, 20).text);
        try std.testing.expectEqualStrings("14:30", wb.shown(s.get(10, 3).?, &b, 20).text);
        try std.testing.expectEqualStrings("2026-2-30", s.get(10, 4).?.value.string);
        try std.testing.expectEqualStrings("2026-01-01", wb.input(0, 10, 0, &b));
        try std.testing.expectEqualStrings("2026-01-01 14:30", wb.input(0, 10, 2, &b));
        // the same format, one cell format, made once:
        try std.testing.expectEqual(s.get(10, 0).?.style, s.get(10, 1).?.style);
        const out = try wb.save(gpa);
        keep = false;
        wb.destroy();
        // (the workbook read takes the bytes):
        const back = try Workbook.open(gpa, out);
        defer back.destroy();
        try back.recalc(0);
        const bs = &back.sheets.items[0];
        try std.testing.expectEqualStrings("2026-01-03", back.shown(bs.get(10, 1).?, &b, 20).text);
        try std.testing.expectEqualStrings("14:30", back.shown(bs.get(10, 3).?, &b, 20).text);
        if (from_file) try std.testing.expectEqualStrings("Hello", bs.get(0, 0).?.value.string);
    }
}
