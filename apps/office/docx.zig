// Word-processing documents (ECMA-376)
const std = @import("std");
pub const xml = @import("xml.zig");
pub const package = @import("package.zig");
pub const text = @import("text.zig");

const Allocator = std.mem.Allocator;
const Package = package.Package;
const List = std.ArrayList(u8);

pub const w_uri = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
const w_uri_strict = "http://purl.oclc.org/ooxml/wordprocessingml/main";
const rel_uri = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
const ct_main = "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml";
const ct_styles = "application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml";
const ct_numbering = "application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml";

// Atom codes above every code point:
pub const c_page: u21 = 0x110000;
// An object shown by its label:
pub const c_object: u21 = 0x110001;
// An object kept, not shown:
pub const c_hidden: u21 = 0x110002;

pub const Tri = enum(u2) { none, on, off };

pub const Flags = packed struct(u8) {
    b: Tri = .none,
    i: Tri = .none,
    u: Tri = .none,
    s: Tri = .none,

    pub fn get(f: Flags, which: Toggle) Tri {
        return switch (which) {
            .bold => f.b,
            .italic => f.i,
            .underline => f.u,
            .strike => f.s,
        };
    }

    pub fn set(f: *Flags, which: Toggle, v: Tri) void {
        switch (which) {
            .bold => f.b = v,
            .italic => f.i = v,
            .underline => f.u = v,
            .strike => f.s = v,
        }
    }

    // The first that is set, of f, then under:
    pub fn over(f: Flags, under: Flags) Flags {
        return .{
            .b = if (f.b != .none) f.b else under.b,
            .i = if (f.i != .none) f.i else under.i,
            .u = if (f.u != .none) f.u else under.u,
            .s = if (f.s != .none) f.s else under.s,
        };
    }
};

pub const Toggle = enum { bold, italic, underline, strike };

pub const Fmt = struct {
    // The rPr element as read ("" none):
    rpr: []const u8,
    // Direct formatting in rpr, and as wanted now:
    base: Flags,
    flags: Flags,
    // The character style's, for display:
    style: Flags,
};

pub const Atom = struct {
    c: u21,
    fmt: u16 = 0,
    wrap: u16 = 0,
    obj: u32 = 0,

    pub fn visible(a: Atom) bool {
        return a.c != c_hidden;
    }
};

pub const Level = enum { run, para };

pub const Object = struct {
    raw: []const u8,
    label: []const u8,
    level: Level,
    // Where the format's writer broke a page:
    page_hint: bool = false,
};

pub const WrapKind = enum { link, other };

// Inline elements around runs (hyperlink, ins, sdt ...):
pub const Wrap = struct {
    open: []const u8,
    close: []const u8,
    kind: WrapKind,
};

pub const Para = struct {
    atoms: std.ArrayListUnmanaged(Atom) = .{},
    start_tag: []const u8 = "",
    ppr: []const u8 = "",
    // Its pStyle (decoded), "" none:
    style: []const u8 = "",
    // numPr of its pPr; 0: numbering taken off
    num_id: ?u32 = null,
    ilvl: u8 = 0,
    page_before: bool = false,
    // As read ("" new):
    raw: []const u8 = "",
    // The slot of document.xml it is written into:
    anchor: u32 = 0,
    // The element it is in (body, cell): joins stay inside it
    container: u32 = 0,
    // 1 + the table's index (0: none), the cell in it:
    table: u32 = 0,
    row: u16 = 0,
    cell: u16 = 0,
    modified: bool = false,

    pub fn len(p: *const Para) usize {
        return p.atoms.items.len;
    }
};

pub const Cell = struct { span: u16 = 1, vcont: bool = false, width: u32 = 0 };
pub const Row = struct { cells: []Cell };
pub const Table = struct { grid: []u32, rows: []Row };

pub const StyleKind = enum { normal, title, heading };

pub const Style = struct {
    id: []const u8,
    name: []const u8,
    based_on: []const u8 = "",
    next: []const u8 = "",
    paragraph: bool = true,
    outline: ?u8 = null,
    num_id: ?u32 = null,
    ilvl: ?u8 = null,
    flags: Flags = .{},
};

pub const NumFmt = enum { bullet, decimal, lower_letter, upper_letter, lower_roman, upper_roman, none };
pub const NumLevel = struct { fmt: NumFmt = .decimal, text: []const u8 = "%1.", start: u32 = 1 };
pub const Abstract = struct { id: u32, levels: [9]NumLevel };
pub const Num = struct { id: u32, abstract: u32, starts: [9]?u32 = .{null} ** 9 };

const Slot = struct { start: usize, end: usize };

pub const Error = error{ BadXml, BadZip, Unsupported, OutOfMemory, NotDocument };

// The styles the editor sets:
pub const SetStyle = enum { normal, title, heading1, heading2, heading3, bullets, numbers };

pub const Doc = struct {
    gpa: Allocator,
    arena: std.heap.ArenaAllocator,
    pkg: Package,
    main: []const u8 = "word/document.xml",
    src: []const u8 = "",
    ns: xml.Ns = .{ .prefix = "w" },
    slots: std.ArrayListUnmanaged(Slot) = .{},
    paras: std.ArrayListUnmanaged(Para) = .{},
    fmts: std.ArrayListUnmanaged(Fmt) = .{},
    wraps: std.ArrayListUnmanaged(Wrap) = .{},
    objects: std.ArrayListUnmanaged(Object) = .{},
    tables: std.ArrayListUnmanaged(Table) = .{},
    styles: std.ArrayListUnmanaged(Style) = .{},
    abstracts: std.ArrayListUnmanaged(Abstract) = .{},
    nums: std.ArrayListUnmanaged(Num) = .{},
    rels: []const package.Rel = &.{},
    default_style: []const u8 = "",
    // Pages from the writer's own breaks:
    page_hints: bool = false,
    // Parts the save adds to:
    styles_part: []const u8 = "word/styles.xml",
    numbering_part: []const u8 = "word/numbering.xml",
    new_styles: List,
    new_abstracts: List,
    new_nums: List,

    pub fn deinit(self: *Doc) void {
        for (self.paras.items) |*p| p.atoms.deinit(self.gpa);
        self.paras.deinit(self.gpa);
        self.new_styles.deinit();
        self.new_abstracts.deinit();
        self.new_nums.deinit();
        self.pkg.deinit();
        self.arena.deinit();
    }

    pub fn alloc(self: *Doc) Allocator {
        return self.arena.allocator();
    }

    fn init(gpa: Allocator, pkg: Package) Doc {
        return .{
            .gpa = gpa,
            .arena = std.heap.ArenaAllocator.init(gpa),
            .pkg = pkg,
            .new_styles = List.init(gpa),
            .new_abstracts = List.init(gpa),
            .new_nums = List.init(gpa),
        };
    }

    // OPENING

    // The bytes must outlive the document
    pub fn open(gpa: Allocator, bytes: []const u8) Error!*Doc {
        return fromPackage(gpa, try Package.open(gpa, bytes));
    }

    // A new, empty document
    pub fn new(gpa: Allocator) Error!*Doc {
        return fromPackage(gpa, try blankPackage(gpa, blank_document));
    }

    // The document takes the package, even on errors
    fn fromPackage(gpa: Allocator, pkg_in: Package) Error!*Doc {
        var pkg = pkg_in;
        const d = gpa.create(Doc) catch |e| {
            pkg.deinit();
            return e;
        };
        d.* = init(gpa, pkg);
        d.load() catch |e| {
            d.destroy();
            return e;
        };
        return d;
    }

    // A new document holding plain text, a paragraph a line
    pub fn fromText(gpa: Allocator, plain: []const u8) Error!*Doc {
        const d = try new(gpa);
        errdefer d.destroy();
        var s = plain;
        if (std.mem.startsWith(u8, s, "\xEF\xBB\xBF")) s = s[3..];
        if (std.mem.endsWith(u8, s, "\n")) s = s[0 .. s.len - 1];
        if (std.mem.endsWith(u8, s, "\r")) s = s[0 .. s.len - 1];
        var it = std.mem.splitScalar(u8, s, '\n');
        var first = true;
        while (it.next()) |line_raw| {
            const line = std.mem.trimRight(u8, line_raw, "\r");
            if (!first) try d.splitPara(d.paras.items.len - 1, d.paras.items[d.paras.items.len - 1].len());
            first = false;
            const pi = d.paras.items.len - 1;
            try d.insertText(pi, 0, line, 0);
        }
        return d;
    }

    pub fn destroy(self: *Doc) void {
        const gpa = self.gpa;
        self.deinit();
        gpa.destroy(self);
    }

    fn load(self: *Doc) Error!void {
        const a = self.alloc();
        // The main part, from the package's relationships:
        if (try self.pkg.read("_rels/.rels")) |r| {
            const rels = package.parseRels(a, r) catch return error.BadXml;
            if (package.relOfType(rels, "/officeDocument")) |rel| {
                var b: [512]u8 = undefined;
                self.main = try a.dupe(u8, package.resolve(&b, "", rel.target));
            }
        }
        self.src = (try self.pkg.read(self.main)) orelse return error.NotDocument;
        var nb: [512]u8 = undefined;
        if (try self.pkg.read(package.relsName(&nb, self.main))) |r| {
            self.rels = package.parseRels(a, r) catch &.{};
        }
        const dir = if (std.mem.lastIndexOfScalar(u8, self.main, '/')) |s| self.main[0 .. s + 1] else "";
        if (package.relOfType(self.rels, "/styles")) |rel| {
            var b: [512]u8 = undefined;
            self.styles_part = try a.dupe(u8, package.resolve(&b, self.main, rel.target));
        } else self.styles_part = try std.fmt.allocPrint(a, "{s}styles.xml", .{dir});
        if (package.relOfType(self.rels, "/numbering")) |rel| {
            var b: [512]u8 = undefined;
            self.numbering_part = try a.dupe(u8, package.resolve(&b, self.main, rel.target));
        } else self.numbering_part = try std.fmt.allocPrint(a, "{s}numbering.xml", .{dir});
        // The format with no properties is number 0:
        try self.fmts.append(a, .{ .rpr = "", .base = .{}, .flags = .{}, .style = .{} });
        try self.wraps.append(a, .{ .open = "", .close = "", .kind = .other });
        if (try self.pkg.read(self.styles_part)) |s| self.parseStyles(s) catch {};
        if (try self.pkg.read(self.numbering_part)) |s| self.parseNumbering(s) catch {};
        var p = Parser{ .d = self, .r = xml.Reader.init(self.src) };
        try p.document();
        if (self.paras.items.len == 0) return error.NotDocument;
    }

    // STYLES

    fn parseStyles(self: *Doc, s: []const u8) !void {
        const a = self.alloc();
        var r = xml.Reader.init(s);
        var ns: xml.Ns = .{ .prefix = "w" };
        while (true) {
            const t = try r.next();
            if (t.kind == .eof) break;
            if (t.kind != .start) continue;
            if (std.mem.eql(u8, xml.localName(t.name), "styles")) {
                ns = .{ .prefix = xml.prefixFor(t.attrs, w_uri) orelse xml.prefixFor(t.attrs, w_uri_strict) orelse "w" };
                continue;
            }
            if (!ns.is(t.name, "style") or t.empty) continue;
            var st: Style = .{
                .id = try xml.decodeAlloc(a, xml.attrLocal(t.attrs, "styleId") orelse ""),
                .name = "",
                .paragraph = std.mem.eql(u8, xml.attrLocal(t.attrs, "type") orelse "paragraph", "paragraph"),
            };
            if (st.paragraph and isOn(xml.attrLocal(t.attrs, "default"))) self.default_style = st.id;
            while (try r.child()) |c| {
                const l = ns.local(c.name) orelse {
                    _ = try r.skip(c);
                    continue;
                };
                const val = xml.attrLocal(c.attrs, "val") orelse "";
                if (std.mem.eql(u8, l, "name")) {
                    st.name = try xml.decodeAlloc(a, val);
                } else if (std.mem.eql(u8, l, "basedOn")) {
                    st.based_on = try xml.decodeAlloc(a, val);
                } else if (std.mem.eql(u8, l, "next")) {
                    st.next = try xml.decodeAlloc(a, val);
                } else if (std.mem.eql(u8, l, "pPr") and !c.empty) {
                    while (try r.child()) |pc| {
                        const pl = ns.local(pc.name) orelse "";
                        if (std.mem.eql(u8, pl, "outlineLvl")) {
                            st.outline = std.fmt.parseInt(u8, xml.attrLocal(pc.attrs, "val") orelse "", 10) catch null;
                        } else if (std.mem.eql(u8, pl, "numPr") and !pc.empty) {
                            while (try r.child()) |nc| {
                                const nl = ns.local(nc.name) orelse "";
                                const nv = xml.attrLocal(nc.attrs, "val") orelse "";
                                if (std.mem.eql(u8, nl, "numId")) st.num_id = std.fmt.parseInt(u32, nv, 10) catch null;
                                if (std.mem.eql(u8, nl, "ilvl")) st.ilvl = std.fmt.parseInt(u8, nv, 10) catch null;
                                _ = try r.skip(nc);
                            }
                            continue;
                        }
                        _ = try r.skip(pc);
                    }
                    continue;
                } else if (std.mem.eql(u8, l, "rPr") and !c.empty) {
                    st.flags = try flagsOf(&r, ns);
                    continue;
                }
                _ = try r.skip(c);
            }
            try self.styles.append(a, st);
        }
    }

    pub fn style(self: *const Doc, id: []const u8) ?*const Style {
        for (self.styles.items) |*s| {
            if (std.mem.eql(u8, s.id, id)) return s;
        }
        return null;
    }

    fn styleByName(self: *const Doc, name: []const u8) ?*const Style {
        for (self.styles.items) |*s| {
            if (s.paragraph and std.ascii.eqlIgnoreCase(s.name, name)) return s;
        }
        return null;
    }

    // Title or heading 1..9, through the basedOn chain:
    pub fn styleClass(self: *const Doc, id_in: []const u8) struct { kind: StyleKind, level: u8 } {
        var id = if (id_in.len == 0) self.default_style else id_in;
        var hops: usize = 0;
        while (hops < 10) : (hops += 1) {
            const s = self.style(id) orelse {
                if (headingLevelOfId(id)) |n| return .{ .kind = .heading, .level = n };
                return .{ .kind = .normal, .level = 0 };
            };
            if (std.ascii.eqlIgnoreCase(s.name, "title")) return .{ .kind = .title, .level = 0 };
            if (headingLevelOfName(s.name)) |n| return .{ .kind = .heading, .level = n };
            if (s.outline) |o| if (o < 9) return .{ .kind = .heading, .level = o + 1 };
            if (s.based_on.len == 0) break;
            id = s.based_on;
        }
        return .{ .kind = .normal, .level = 0 };
    }

    fn styleNum(self: *const Doc, id_in: []const u8) ?struct { num: u32, ilvl: u8 } {
        var id = if (id_in.len == 0) self.default_style else id_in;
        var hops: usize = 0;
        while (hops < 10) : (hops += 1) {
            const s = self.style(id) orelse return null;
            if (s.num_id) |n| return .{ .num = n, .ilvl = s.ilvl orelse 0 };
            if (s.based_on.len == 0) return null;
            id = s.based_on;
        }
        return null;
    }

    pub fn styleFlags(self: *const Doc, id_in: []const u8) Flags {
        var f: Flags = .{};
        var id = id_in;
        var hops: usize = 0;
        while (hops < 10 and id.len > 0) : (hops += 1) {
            const s = self.style(id) orelse break;
            f = f.over(s.flags);
            id = s.based_on;
        }
        return f;
    }

    // The style's name, for the status line:
    pub fn styleName(self: *const Doc, id: []const u8) []const u8 {
        const s = self.style(if (id.len == 0) self.default_style else id) orelse return if (id.len == 0) "Normal" else id;
        return if (s.name.len > 0) s.name else s.id;
    }

    // NUMBERING

    fn parseNumbering(self: *Doc, s: []const u8) !void {
        const a = self.alloc();
        var r = xml.Reader.init(s);
        var ns: xml.Ns = .{ .prefix = "w" };
        while (true) {
            const t = try r.next();
            if (t.kind == .eof) break;
            if (t.kind != .start) continue;
            if (std.mem.eql(u8, xml.localName(t.name), "numbering")) {
                ns = .{ .prefix = xml.prefixFor(t.attrs, w_uri) orelse xml.prefixFor(t.attrs, w_uri_strict) orelse "w" };
                continue;
            }
            if (ns.is(t.name, "abstractNum") and !t.empty) {
                var abs: Abstract = .{
                    .id = std.fmt.parseInt(u32, xml.attrLocal(t.attrs, "abstractNumId") orelse "", 10) catch 0,
                    .levels = undefined,
                };
                for (&abs.levels, 0..) |*l, i| l.* = defaultLevel(@intCast(i), .decimal);
                while (try r.child()) |c| {
                    if (ns.is(c.name, "lvl") and !c.empty) {
                        const il = std.fmt.parseInt(u8, xml.attrLocal(c.attrs, "ilvl") orelse "", 10) catch 9;
                        const lvl = try parseLevel(&r, ns, a);
                        if (il < 9) abs.levels[il] = lvl;
                        continue;
                    }
                    _ = try r.skip(c);
                }
                try self.abstracts.append(a, abs);
            } else if (ns.is(t.name, "num") and !t.empty) {
                var num: Num = .{
                    .id = std.fmt.parseInt(u32, xml.attrLocal(t.attrs, "numId") orelse "", 10) catch 0,
                    .abstract = 0,
                };
                while (try r.child()) |c| {
                    if (ns.is(c.name, "abstractNumId")) {
                        num.abstract = std.fmt.parseInt(u32, xml.attrLocal(c.attrs, "val") orelse "", 10) catch 0;
                    } else if (ns.is(c.name, "lvlOverride") and !c.empty) {
                        const il = std.fmt.parseInt(u8, xml.attrLocal(c.attrs, "ilvl") orelse "", 10) catch 9;
                        while (try r.child()) |oc| {
                            if (ns.is(oc.name, "startOverride") and il < 9) {
                                num.starts[il] = std.fmt.parseInt(u32, xml.attrLocal(oc.attrs, "val") orelse "", 10) catch null;
                            }
                            _ = try r.skip(oc);
                        }
                        continue;
                    }
                    _ = try r.skip(c);
                }
                try self.nums.append(a, num);
            }
        }
    }

    fn findNum(self: *const Doc, id: u32) ?*const Num {
        for (self.nums.items) |*n| {
            if (n.id == id) return n;
        }
        return null;
    }

    fn findAbstract(self: *const Doc, id: u32) ?*const Abstract {
        for (self.abstracts.items) |*n| {
            if (n.id == id) return n;
        }
        return null;
    }

    // The paragraph's list and level; null: not in a list
    pub fn numbering(self: *const Doc, p: *const Para) ?struct { num: u32, ilvl: u8 } {
        if (p.num_id) |n| {
            if (n == 0) return null;
            return .{ .num = n, .ilvl = p.ilvl };
        }
        if (self.styleNum(p.style)) |sn| return .{ .num = sn.num, .ilvl = sn.ilvl };
        return null;
    }

    pub fn level(self: *const Doc, num: u32, ilvl: u8) ?NumLevel {
        const n = self.findNum(num) orelse return null;
        const abs = self.findAbstract(n.abstract) orelse return null;
        var l = abs.levels[@min(ilvl, 8)];
        if (n.starts[@min(ilvl, 8)]) |s| l.start = s;
        return l;
    }

    // FORMATS

    pub fn fmtIndex(self: *Doc, f: Fmt) !u16 {
        for (self.fmts.items, 0..) |e, i| {
            if (e.rpr.ptr == f.rpr.ptr and e.rpr.len == f.rpr.len and e.flags == f.flags) return @intCast(i);
        }
        if (self.fmts.items.len >= std.math.maxInt(u16)) return 0;
        try self.fmts.append(self.alloc(), f);
        return @intCast(self.fmts.items.len - 1);
    }

    // What the atom looks like: direct formatting over its
    // character style over its paragraph style
    pub fn shown(self: *const Doc, p: *const Para, a: Atom) Flags {
        const f = self.fmts.items[a.fmt];
        var fl = f.flags.over(f.style).over(self.styleFlags(if (p.style.len > 0) p.style else self.default_style));
        if (self.wraps.items[a.wrap].kind == .link and fl.u == .none) fl.u = .on;
        return fl;
    }

    // EDITING

    fn touch(self: *Doc, pi: usize) void {
        self.paras.items[pi].modified = true;
    }

    // UTF-8 inserted at atom index at, in format fmt (wrapper
    // from the atom before)
    pub fn insertText(self: *Doc, pi: usize, at: usize, s: []const u8, fmt: u16) !void {
        const p = &self.paras.items[pi];
        const wrap: u16 = if (at > 0) p.atoms.items[at - 1].wrap else if (p.atoms.items.len > 0) p.atoms.items[0].wrap else 0;
        var atoms = std.ArrayList(Atom).init(self.gpa);
        defer atoms.deinit();
        var i: usize = 0;
        while (i < s.len) {
            const g = text.glyphAt(s, i);
            i += g.len;
            var c = g.cp;
            if (c == '\r') continue;
            if (c < 0x20 and c != '\t' and c != '\n') c = ' ';
            try atoms.append(.{ .c = c, .fmt = fmt, .wrap = wrap });
        }
        try p.atoms.insertSlice(self.gpa, at, atoms.items);
        self.touch(pi);
    }

    pub fn insertAtoms(self: *Doc, pi: usize, at: usize, atoms: []const Atom) !void {
        try self.paras.items[pi].atoms.insertSlice(self.gpa, at, atoms);
        self.touch(pi);
    }

    // Visible atoms in [from, to) go; hidden ones stay
    pub fn deleteRange(self: *Doc, pi: usize, from: usize, to: usize) void {
        const p = &self.paras.items[pi];
        var w = from;
        for (from..to) |i| {
            const a = p.atoms.items[i];
            if (!a.visible()) {
                p.atoms.items[w] = a;
                w += 1;
            }
        }
        const n = p.atoms.items.len;
        std.mem.copyForwards(Atom, p.atoms.items[w..], p.atoms.items[to..n]);
        p.atoms.items.len = n - (to - w);
        self.touch(pi);
    }

    // A new paragraph after pi with the atoms from at on
    pub fn splitPara(self: *Doc, pi: usize, at: usize) !void {
        const old = &self.paras.items[pi];
        var np: Para = .{
            .start_tag = try stripIds(self.alloc(), old.start_tag),
            .ppr = old.ppr,
            .style = old.style,
            .num_id = old.num_id,
            .ilvl = old.ilvl,
            .anchor = old.anchor,
            .container = old.container,
            .table = old.table,
            .row = old.row,
            .cell = old.cell,
            .modified = true,
        };
        try np.atoms.appendSlice(self.gpa, old.atoms.items[at..]);
        old.atoms.items.len = at;
        old.modified = true;
        // A section's properties stay with its last paragraph:
        if (std.mem.indexOf(u8, old.ppr, "sectPr") != null) {
            old.ppr = try self.withoutChild(old.ppr, "sectPr");
        }
        const style_id = old.style;
        try self.paras.insert(self.gpa, pi + 1, np);
        // After a title or heading comes its next style:
        const cls = self.styleClass(style_id);
        if (cls.kind != .normal and at == self.paras.items[pi].len() and self.paras.items[pi + 1].len() == 0) {
            const next = if (self.style(style_id)) |s| s.next else "";
            if (next.len == 0 or self.styleClass(next).kind == .normal) {
                try self.setParaStyle(pi + 1, next);
            }
        }
    }

    pub fn canJoin(self: *const Doc, pi: usize) bool {
        if (pi + 1 >= self.paras.items.len) return false;
        return self.paras.items[pi].container == self.paras.items[pi + 1].container;
    }

    // Paragraph pi + 1 into pi
    pub fn joinNext(self: *Doc, pi: usize) !void {
        if (!self.canJoin(pi)) return;
        var next = self.paras.orderedRemove(pi + 1);
        defer next.atoms.deinit(self.gpa);
        const p = &self.paras.items[pi];
        if (p.len() == 0 and p.ppr.len == 0 and next.ppr.len > 0) {
            p.ppr = next.ppr;
            p.style = next.style;
            p.num_id = next.num_id;
            p.ilvl = next.ilvl;
        }
        try p.atoms.appendSlice(self.gpa, next.atoms.items);
        p.modified = true;
    }

    // On over [from, to), or off if on there already; the new value
    pub fn toggle(self: *Doc, pi: usize, from: usize, to: usize, which: Toggle) !bool {
        const all = self.allOn(pi, from, to, which);
        try self.setFlag(pi, from, to, which, !all);
        return !all;
    }

    pub fn allOn(self: *const Doc, pi: usize, from: usize, to: usize, which: Toggle) bool {
        const p = &self.paras.items[pi];
        var any = false;
        for (p.atoms.items[from..to]) |a| {
            if (!a.visible()) continue;
            any = true;
            if (self.shown(p, a).get(which) != .on) return false;
        }
        return any;
    }

    pub fn setFlag(self: *Doc, pi: usize, from: usize, to: usize, which: Toggle, on: bool) !void {
        const p = &self.paras.items[pi];
        const para_style = self.styleFlags(if (p.style.len > 0) p.style else self.default_style);
        for (p.atoms.items[from..to]) |*a| {
            if (!a.visible()) continue;
            var f = self.fmts.items[a.fmt];
            const inherited = f.style.over(para_style).get(which) == .on;
            f.flags.set(which, if (on == inherited) .none else if (on) .on else .off);
            a.fmt = try self.fmtIndex(f);
        }
        self.touch(pi);
    }

    // The paragraph's style by id ("" the default), numbering off
    fn setParaStyle(self: *Doc, pi: usize, id: []const u8) !void {
        const p = &self.paras.items[pi];
        p.ppr = try self.withProps(p.ppr, if (id.len > 0) id else null, null);
        p.style = id;
        p.num_id = null;
        p.modified = true;
    }

    pub fn setStyle(self: *Doc, pi: usize, which: SetStyle) !void {
        const p = &self.paras.items[pi];
        switch (which) {
            .normal => {
                p.ppr = try self.withProps(p.ppr, "", 0);
                p.style = "";
                // Numbering of the default style is switched off:
                p.num_id = if (self.styleNum("") != null) @as(?u32, 0) else null;
            },
            .title, .heading1, .heading2, .heading3 => {
                const id = try self.ensureStyle(which);
                // Direct numbering goes, the style's own stays:
                p.ppr = try self.withoutChild(try self.withProps(p.ppr, id, null), "numPr");
                p.style = id;
                p.num_id = null;
            },
            .bullets, .numbers => {
                const num = try self.ensureList(which == .bullets);
                const lp = self.styleByName("List Paragraph");
                const id: []const u8 = if (lp) |s| s.id else "";
                p.ppr = try self.withProps(p.ppr, id, num);
                p.style = id;
                p.num_id = num;
                p.ilvl = 0;
            },
        }
        p.modified = true;
    }

    // The style's id, added to the styles part if missing:
    fn ensureStyle(self: *Doc, which: SetStyle) ![]const u8 {
        const name: []const u8, const id: []const u8, const lv: u8 = switch (which) {
            .title => .{ "Title", "Title", 0 },
            .heading1 => .{ "heading 1", "Heading1", 1 },
            .heading2 => .{ "heading 2", "Heading2", 2 },
            else => .{ "heading 3", "Heading3", 3 },
        };
        if (self.styleByName(name)) |s| return s.id;
        if (self.style(id) == null) {
            const a = self.alloc();
            const q = self.ns.prefix;
            const size: u32 = switch (lv) {
                0 => 56,
                1 => 32,
                2 => 26,
                else => 24,
            };
            const outline = if (lv == 0) "" else try std.fmt.allocPrint(a, "<{s}:outlineLvl {s}:val=\"{d}\"/>", .{ q, q, lv - 1 });
            try self.new_styles.writer().print(
                "<{0s}:style {0s}:type=\"paragraph\" {0s}:styleId=\"{1s}\"><{0s}:name {0s}:val=\"{2s}\"/><{0s}:basedOn {0s}:val=\"{3s}\"/>" ++
                    "<{0s}:next {0s}:val=\"{3s}\"/><{0s}:qFormat/><{0s}:pPr><{0s}:keepNext/><{0s}:spacing {0s}:before=\"240\" {0s}:after=\"60\"/>{4s}</{0s}:pPr>" ++
                    "<{0s}:rPr><{0s}:b/><{0s}:sz {0s}:val=\"{5d}\"/></{0s}:rPr></{0s}:style>",
                .{ q, id, name, if (self.default_style.len > 0) self.default_style else "Normal", outline, size },
            );
            try self.styles.append(a, .{
                .id = id,
                .name = name,
                .outline = if (lv == 0) null else lv - 1,
                .flags = .{ .b = .on },
            });
        }
        return id;
    }

    // A list numbering with bullets or numbers; added to the
    // numbering part if there is none
    fn ensureList(self: *Doc, bullets: bool) !u32 {
        for (self.nums.items) |n| {
            const abs = self.findAbstract(n.abstract) orelse continue;
            const f = abs.levels[0].fmt;
            if (bullets and f == .bullet) return n.id;
            if (!bullets and f == .decimal) return n.id;
        }
        var abs_id: u32 = 0;
        for (self.abstracts.items) |x| abs_id = @max(abs_id, x.id + 1);
        var num_id: u32 = 1;
        for (self.nums.items) |x| num_id = @max(num_id, x.id + 1);
        const q = self.ns.prefix;
        const w = self.new_abstracts.writer();
        try w.print("<{0s}:abstractNum {0s}:abstractNumId=\"{1d}\"><{0s}:multiLevelType {0s}:val=\"hybridMultilevel\"/>", .{ q, abs_id });
        var abs: Abstract = .{ .id = abs_id, .levels = undefined };
        for (0..9) |i| {
            const l = defaultLevel(@intCast(i), if (bullets) .bullet else .decimal);
            abs.levels[i] = l;
            try w.print("<{0s}:lvl {0s}:ilvl=\"{1d}\"><{0s}:start {0s}:val=\"1\"/><{0s}:numFmt {0s}:val=\"{2s}\"/>" ++
                "<{0s}:lvlText {0s}:val=\"{3s}\"/><{0s}:lvlJc {0s}:val=\"left\"/><{0s}:pPr><{0s}:ind {0s}:left=\"{4d}\" {0s}:hanging=\"360\"/></{0s}:pPr></{0s}:lvl>", .{
                q, i, fmtName(l.fmt), l.text, 720 * (i + 1),
            });
        }
        try w.print("</{0s}:abstractNum>", .{q});
        try self.new_nums.writer().print("<{0s}:num {0s}:numId=\"{1d}\"><{0s}:abstractNumId {0s}:val=\"{2d}\"/></{0s}:num>", .{ q, num_id, abs_id });
        const a = self.alloc();
        try self.abstracts.append(a, abs);
        try self.nums.append(a, .{ .id = num_id, .abstract = abs_id });
        return num_id;
    }

    // PROPERTY ELEMENTS

    // pPr with pStyle set (null: as is, "": none) and numPr set
    // the same way (null: as is, 0: none)
    fn withProps(self: *Doc, ppr: []const u8, style_id: ?[]const u8, num: ?u32) ![]const u8 {
        const a = self.alloc();
        var kids = std.ArrayList(Kid).init(a);
        var head: []const u8 = "";
        try self.children(ppr, &kids, &head);
        const q = self.ns.prefix;
        if (style_id) |id| {
            removeKid(&kids, "pStyle");
            if (id.len > 0) {
                var v = List.init(a);
                try xml.escapeAttr(&v, id);
                try kids.append(.{ .local = "pStyle", .raw = try std.fmt.allocPrint(a, "<{0s}:pStyle {0s}:val=\"{1s}\"/>", .{ q, v.items }) });
            }
            // A heading's direct outline level would contradict it:
            removeKid(&kids, "outlineLvl");
        }
        if (num) |n| {
            removeKid(&kids, "numPr");
            if (n != 0) {
                try kids.append(.{ .local = "numPr", .raw = try std.fmt.allocPrint(a, "<{0s}:numPr><{0s}:ilvl {0s}:val=\"0\"/><{0s}:numId {0s}:val=\"{1d}\"/></{0s}:numPr>", .{ q, n }) });
            } else if (self.styleNum(if (style_id) |s| s else "") != null) {
                try kids.append(.{ .local = "numPr", .raw = try std.fmt.allocPrint(a, "<{0s}:numPr><{0s}:numId {0s}:val=\"0\"/></{0s}:numPr>", .{q}) });
            }
        }
        return self.rebuild(head, "pPr", &kids, &ppr_order);
    }

    fn withoutChild(self: *Doc, el: []const u8, local: []const u8) ![]const u8 {
        const a = self.alloc();
        var kids = std.ArrayList(Kid).init(a);
        var head: []const u8 = "";
        try self.children(el, &kids, &head);
        removeKid(&kids, local);
        return self.rebuild(head, "pPr", &kids, &ppr_order);
    }

    // rPr for format f:
    fn rprFor(self: *Doc, f: Fmt) ![]const u8 {
        if (f.flags == f.base) return f.rpr;
        const a = self.alloc();
        var kids = std.ArrayList(Kid).init(a);
        var head: []const u8 = "";
        try self.children(f.rpr, &kids, &head);
        const q = self.ns.prefix;
        const names = [_][]const u8{ "b", "i", "u", "strike" };
        const vals = [_]Tri{ f.flags.b, f.flags.i, f.flags.u, f.flags.s };
        const bases = [_]Tri{ f.base.b, f.base.i, f.base.u, f.base.s };
        for (names, vals, bases) |n, v, b| {
            if (v == b) continue;
            removeKid(&kids, n);
            const raw: []const u8 = switch (v) {
                .none => continue,
                .on => if (std.mem.eql(u8, n, "u"))
                    try std.fmt.allocPrint(a, "<{0s}:u {0s}:val=\"single\"/>", .{q})
                else
                    try std.fmt.allocPrint(a, "<{s}:{s}/>", .{ q, n }),
                .off => if (std.mem.eql(u8, n, "u"))
                    try std.fmt.allocPrint(a, "<{0s}:u {0s}:val=\"none\"/>", .{q})
                else
                    try std.fmt.allocPrint(a, "<{0s}:{1s} {0s}:val=\"0\"/>", .{ q, n }),
            };
            try kids.append(.{ .local = n, .raw = raw });
        }
        return self.rebuild(head, "rPr", &kids, &rpr_order);
    }

    const Kid = struct { local: []const u8, raw: []const u8, other: bool = false };

    // The element's children as raw XML, its start tag:
    fn children(self: *Doc, el: []const u8, kids: *std.ArrayList(Kid), head: *[]const u8) !void {
        if (el.len == 0) return;
        var r = xml.Reader.init(el);
        const top = try r.next();
        if (top.kind != .start) return;
        head.* = el[top.start..top.end];
        if (top.empty) {
            head.* = "";
            return;
        }
        while (try r.child()) |c| {
            const e = try r.skip(c);
            const l = self.ns.local(c.name);
            try kids.append(.{ .local = l orelse c.name, .raw = el[c.start..e.end], .other = l == null });
        }
    }

    fn rebuild(self: *Doc, head: []const u8, local: []const u8, kids: *std.ArrayList(Kid), order: []const []const u8) ![]const u8 {
        if (kids.items.len == 0) return "";
        const a = self.alloc();
        std.sort.insertion(Kid, kids.items, order, kidBefore);
        var out = List.init(a);
        if (head.len > 0) {
            try out.appendSlice(head);
        } else try out.writer().print("<{s}:{s}>", .{ self.ns.prefix, local });
        for (kids.items) |k| try out.appendSlice(k.raw);
        try out.writer().print("</{s}:{s}>", .{ self.ns.prefix, local });
        return out.toOwnedSlice();
    }

    fn kidBefore(order: []const []const u8, x: Kid, y: Kid) bool {
        return kidRank(order, x) < kidRank(order, y);
    }

    fn kidRank(order: []const []const u8, k: Kid) usize {
        if (k.other) return order.len;
        for (order, 0..) |n, i| {
            if (std.mem.eql(u8, n, k.local)) return i;
        }
        return order.len;
    }

    fn removeKid(kids: *std.ArrayList(Kid), local: []const u8) void {
        var i: usize = 0;
        while (i < kids.items.len) {
            if (!kids.items[i].other and std.mem.eql(u8, kids.items[i].local, local)) {
                _ = kids.orderedRemove(i);
            } else i += 1;
        }
    }

    // SAVING

    // The package as a .docx file, in gpa's memory
    pub fn save(self: *Doc, gpa: Allocator) ![]u8 {
        const body = try self.serialize(gpa);
        defer gpa.free(body);
        try self.pkg.put(self.main, body);
        try self.saveStyles();
        try self.saveNumbering();
        return self.pkg.write(gpa);
    }

    pub fn serialize(self: *Doc, gpa: Allocator) ![]u8 {
        var out = List.init(gpa);
        errdefer out.deinit();
        var at: usize = 0;
        var pi: usize = 0;
        for (self.slots.items, 0..) |slot, si| {
            try out.appendSlice(self.src[at..slot.start]);
            const first = pi;
            while (pi < self.paras.items.len and self.paras.items[pi].anchor == si) pi += 1;
            const n = pi - first;
            if (n == 1 and !self.paras.items[first].modified and self.paras.items[first].raw.len > 0) {
                try out.appendSlice(self.paras.items[first].raw);
            } else {
                for (self.paras.items[first..pi]) |*p| try self.writePara(&out, p);
            }
            at = slot.end;
        }
        try out.appendSlice(self.src[at..]);
        return out.toOwnedSlice();
    }

    fn writePara(self: *Doc, out: *List, p: *const Para) !void {
        const q = self.ns.prefix;
        if (p.start_tag.len > 0) {
            if (std.mem.endsWith(u8, p.start_tag, "/>")) {
                try out.appendSlice(p.start_tag[0 .. p.start_tag.len - 2]);
                try out.append('>');
            } else try out.appendSlice(p.start_tag);
        } else try out.writer().print("<{s}:p>", .{q});
        try out.appendSlice(p.ppr);
        var wrap: u16 = 0;
        var fmt: ?u16 = null;
        var in_t = false;
        for (p.atoms.items) |a| {
            const obj: ?Object = if (a.c == c_object or a.c == c_hidden) self.objects.items[a.obj] else null;
            const para_level = if (obj) |o| o.level == .para else false;
            if (a.wrap != wrap) {
                try self.endRun(out, &fmt, &in_t);
                try out.appendSlice(self.wraps.items[wrap].close);
                wrap = a.wrap;
                try out.appendSlice(self.wraps.items[wrap].open);
            }
            if (para_level) {
                try self.endRun(out, &fmt, &in_t);
                try out.appendSlice(obj.?.raw);
                continue;
            }
            if (fmt != a.fmt) {
                try self.endRun(out, &fmt, &in_t);
                try out.writer().print("<{s}:r>", .{q});
                try out.appendSlice(try self.rprFor(self.fmts.items[a.fmt]));
                fmt = a.fmt;
            }
            switch (a.c) {
                '\t', '\n', c_page, c_object, c_hidden => {
                    if (in_t) try out.writer().print("</{s}:t>", .{q});
                    in_t = false;
                    switch (a.c) {
                        '\t' => try out.writer().print("<{s}:tab/>", .{q}),
                        '\n' => try out.writer().print("<{s}:br/>", .{q}),
                        c_page => try out.writer().print("<{0s}:br {0s}:type=\"page\"/>", .{q}),
                        else => try out.appendSlice(obj.?.raw),
                    }
                },
                else => {
                    if (!in_t) try out.writer().print("<{s}:t xml:space=\"preserve\">", .{q});
                    in_t = true;
                    var buf: [4]u8 = undefined;
                    try xml.escapeText(out, text.encode(a.c, &buf));
                },
            }
        }
        try self.endRun(out, &fmt, &in_t);
        try out.appendSlice(self.wraps.items[wrap].close);
        try out.writer().print("</{s}:p>", .{q});
    }

    fn endRun(self: *Doc, out: *List, fmt: *?u16, in_t: *bool) !void {
        const q = self.ns.prefix;
        if (in_t.*) try out.writer().print("</{s}:t>", .{q});
        in_t.* = false;
        if (fmt.* != null) try out.writer().print("</{s}:r>", .{q});
        fmt.* = null;
    }

    fn saveStyles(self: *Doc) !void {
        if (self.new_styles.items.len == 0) return;
        const a = self.alloc();
        var out = List.init(a);
        if (try self.pkg.read(self.styles_part)) |old| {
            const close = std.mem.lastIndexOf(u8, old, "</") orelse return error.BadXml;
            try out.appendSlice(old[0..close]);
            try out.appendSlice(self.new_styles.items);
            try out.appendSlice(old[close..]);
        } else {
            try out.writer().print("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<{0s}:styles xmlns:{0s}=\"" ++ w_uri ++ "\">", .{self.ns.prefix});
            try out.appendSlice(self.new_styles.items);
            try out.writer().print("</{s}:styles>", .{self.ns.prefix});
            try self.addPart(self.styles_part, "/styles", ct_styles);
        }
        try self.pkg.put(self.styles_part, out.items);
        self.new_styles.clearRetainingCapacity();
    }

    fn saveNumbering(self: *Doc) !void {
        if (self.new_nums.items.len == 0) return;
        const a = self.alloc();
        var out = List.init(a);
        const q = self.ns.prefix;
        if (try self.pkg.read(self.numbering_part)) |old| {
            // abstractNum before the first num, num at the end:
            var r = xml.Reader.init(old);
            var first_num: ?usize = null;
            var tail: ?usize = null;
            while (true) {
                const t = r.next() catch break;
                if (t.kind == .eof) break;
                if (t.kind == .start and first_num == null and self.ns.is(t.name, "num")) first_num = t.start;
                if (t.kind == .start and tail == null and self.ns.is(t.name, "numIdMacAtCleanup")) tail = t.start;
                if (t.kind == .end and std.mem.eql(u8, xml.localName(t.name), "numbering")) {
                    if (tail == null) tail = t.start;
                }
            }
            const end = tail orelse return error.BadXml;
            const mid = first_num orelse end;
            try out.appendSlice(old[0..mid]);
            try out.appendSlice(self.new_abstracts.items);
            try out.appendSlice(old[mid..end]);
            try out.appendSlice(self.new_nums.items);
            try out.appendSlice(old[end..]);
        } else {
            try out.writer().print("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<{0s}:numbering xmlns:{0s}=\"" ++ w_uri ++ "\">", .{q});
            try out.appendSlice(self.new_abstracts.items);
            try out.appendSlice(self.new_nums.items);
            try out.writer().print("</{s}:numbering>", .{q});
            try self.addPart(self.numbering_part, "/numbering", ct_numbering);
        }
        try self.pkg.put(self.numbering_part, out.items);
        self.new_abstracts.clearRetainingCapacity();
        self.new_nums.clearRetainingCapacity();
    }

    fn addPart(self: *Doc, part: []const u8, rel_suffix: []const u8, content_type: []const u8) !void {
        const dir_len = if (std.mem.lastIndexOfScalar(u8, self.main, '/')) |s| s + 1 else 0;
        const target = if (std.mem.startsWith(u8, part, self.main[0..dir_len])) part[dir_len..] else part;
        var tb: [600]u8 = undefined;
        const rel_type = std.fmt.bufPrint(&tb, "{s}{s}", .{ rel_uri, rel_suffix }) catch return error.BadXml;
        _ = try package.addRel(&self.pkg, self.main, rel_type, target);
        try package.addOverride(&self.pkg, part, content_type);
    }

    // PLAIN TEXT

    // An atom's text for searching and plain-text saving:
    pub fn atomText(self: *const Doc, a: Atom, buf: *[4]u8) []const u8 {
        return switch (a.c) {
            c_hidden => "",
            c_object => self.objects.items[a.obj].label,
            c_page => "\x0c",
            else => text.encode(a.c, buf),
        };
    }

    // The document as text, CRLF line ends:
    pub fn plainText(self: *Doc, gpa: Allocator) ![]u8 {
        var out = List.init(gpa);
        errdefer out.deinit();
        var nb = Numberer.init(gpa);
        defer nb.deinit();
        var i: usize = 0;
        while (i < self.paras.items.len) {
            const p = &self.paras.items[i];
            if (p.table != 0) {
                // A table's row a line, its cells tab separated:
                const t = p.table;
                var row: ?u16 = null;
                var cell: u16 = 0;
                while (i < self.paras.items.len and self.paras.items[i].table == t) : (i += 1) {
                    const c = &self.paras.items[i];
                    if (row != null and row.? != c.row) try out.appendSlice("\r\n");
                    if (row != null and row.? == c.row) try out.appendSlice(if (cell == c.cell) " " else "\t");
                    row = c.row;
                    cell = c.cell;
                    try self.appendText(&out, c);
                }
                try out.appendSlice("\r\n");
                continue;
            }
            var mb: [64]u8 = undefined;
            if (try nb.marker(self, p, &mb)) |m| {
                try out.appendNTimes(' ', 2 * @as(usize, p.ilvl));
                try out.appendSlice(m);
                try out.append(' ');
            }
            try self.appendText(&out, p);
            try out.appendSlice("\r\n");
            i += 1;
        }
        return out.toOwnedSlice();
    }

    fn appendText(self: *const Doc, out: *List, p: *const Para) !void {
        for (p.atoms.items) |a| {
            var b: [4]u8 = undefined;
            const s = self.atomText(a, &b);
            if (std.mem.eql(u8, s, "\n")) {
                try out.appendSlice("\r\n");
            } else try out.appendSlice(s);
        }
    }
};

// List markers in document order
pub const Numberer = struct {
    counts: std.AutoHashMap(u32, [9]u32),

    pub fn init(gpa: Allocator) Numberer {
        return .{ .counts = std.AutoHashMap(u32, [9]u32).init(gpa) };
    }

    pub fn deinit(self: *Numberer) void {
        self.counts.deinit();
    }

    // The paragraph's marker, counting it; null: not in a list
    pub fn marker(self: *Numberer, d: *const Doc, p: *const Para, buf: []u8) !?[]const u8 {
        const n = d.numbering(p) orelse return null;
        const il = @min(n.ilvl, 8);
        const lvl = d.level(n.num, il) orelse return null;
        // Lists of one abstract numbering count together:
        const key = if (d.findNum(n.num)) |x| x.abstract else n.num;
        const gop = try self.counts.getOrPut(key);
        if (!gop.found_existing) gop.value_ptr.* = .{0} ** 9;
        const c = gop.value_ptr;
        for (0..9) |k| {
            if (k > il) c[k] = 0;
        }
        c[il] = if (c[il] == 0) lvl.start else c[il] + 1;
        if (lvl.fmt == .none) return "";
        if (lvl.fmt == .bullet) return bulletOf(lvl.text, buf);
        // %1 ... %9 replaced by the levels' counters:
        var w: usize = 0;
        var i: usize = 0;
        const t = lvl.text;
        while (i < t.len and w + 16 < buf.len) {
            if (t[i] == '%' and i + 1 < t.len and t[i + 1] >= '1' and t[i + 1] <= '9') {
                const k = t[i + 1] - '1';
                const kl = d.level(n.num, k) orelse lvl;
                const v = if (c[k] == 0) kl.start else c[k];
                w += formatCount(buf[w..], v, kl.fmt);
                i += 2;
                continue;
            }
            buf[w] = t[i];
            w += 1;
            i += 1;
        }
        return buf[0..w];
    }
};

fn bulletOf(lvl_text: []const u8, buf: []u8) []const u8 {
    const g = text.glyphAt(lvl_text, 0);
    // Symbol-font bullets live in the private use area:
    if (lvl_text.len == 0 or (g.cp >= 0xE000 and g.cp <= 0xF8FF)) return "\u{2022}";
    if (g.cp == 'o') return "\u{25E6}";
    const n = @min(lvl_text.len, buf.len);
    @memcpy(buf[0..n], lvl_text[0..n]);
    return buf[0..n];
}

fn formatCount(buf: []u8, v: u32, f: NumFmt) usize {
    switch (f) {
        .lower_letter, .upper_letter => {
            // Letters a..z, then aa, bb and so on:
            const base: u8 = if (f == .lower_letter) 'a' else 'A';
            const k = (v -| 1) % 26;
            const times = (v -| 1) / 26 + 1;
            var w: usize = 0;
            while (w < times and w < 8) : (w += 1) buf[w] = base + @as(u8, @intCast(k));
            return w;
        },
        .lower_roman, .upper_roman => {
            const vals = [_]u32{ 1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1 };
            const syms = [_][]const u8{ "m", "cm", "d", "cd", "c", "xc", "l", "xl", "x", "ix", "v", "iv", "i" };
            var x: u32 = @min(v, 3999);
            var w: usize = 0;
            for (vals, syms) |n, s| {
                while (x >= n and w + 2 < buf.len) {
                    for (s) |ch| {
                        buf[w] = if (f == .upper_roman) std.ascii.toUpper(ch) else ch;
                        w += 1;
                    }
                    x -= n;
                }
            }
            return w;
        },
        else => return (std.fmt.bufPrint(buf, "{d}", .{v}) catch buf[0..0]).len,
    }
}

fn defaultLevel(i: u8, f: NumFmt) NumLevel {
    if (f == .bullet) {
        const marks = [_][]const u8{ "\u{2022}", "o", "\u{25AA}" };
        return .{ .fmt = .bullet, .text = marks[i % 3] };
    }
    const fmts = [_]NumFmt{ .decimal, .lower_letter, .lower_roman };
    const texts = [_][]const u8{ "%1.", "%2.", "%3.", "%4.", "%5.", "%6.", "%7.", "%8.", "%9." };
    return .{ .fmt = fmts[i % 3], .text = texts[i] };
}

fn fmtName(f: NumFmt) []const u8 {
    return switch (f) {
        .bullet => "bullet",
        .decimal => "decimal",
        .lower_letter => "lowerLetter",
        .upper_letter => "upperLetter",
        .lower_roman => "lowerRoman",
        .upper_roman => "upperRoman",
        .none => "none",
    };
}

fn parseNumFmt(v: []const u8) NumFmt {
    if (std.mem.eql(u8, v, "bullet")) return .bullet;
    if (std.mem.eql(u8, v, "lowerLetter")) return .lower_letter;
    if (std.mem.eql(u8, v, "upperLetter")) return .upper_letter;
    if (std.mem.eql(u8, v, "lowerRoman")) return .lower_roman;
    if (std.mem.eql(u8, v, "upperRoman")) return .upper_roman;
    if (std.mem.eql(u8, v, "none")) return .none;
    return .decimal;
}

fn parseLevel(r: *xml.Reader, ns: xml.Ns, a: Allocator) !NumLevel {
    var l: NumLevel = .{};
    while (try r.child()) |c| {
        const v = xml.attrLocal(c.attrs, "val") orelse "";
        if (ns.is(c.name, "numFmt")) l.fmt = parseNumFmt(v);
        if (ns.is(c.name, "lvlText")) l.text = try xml.decodeAlloc(a, v);
        if (ns.is(c.name, "start")) l.start = std.fmt.parseInt(u32, v, 10) catch 1;
        _ = try r.skip(c);
    }
    return l;
}

fn isOn(v: ?[]const u8) bool {
    const s = v orelse return false;
    return std.mem.eql(u8, s, "1") or std.mem.eql(u8, s, "true") or std.mem.eql(u8, s, "on");
}

// w:b, w:b w:val="0" ...
fn triOf(attrs: []const u8) Tri {
    const v = xml.attrLocal(attrs, "val") orelse return .on;
    if (std.mem.eql(u8, v, "0") or std.mem.eql(u8, v, "false") or std.mem.eql(u8, v, "off") or std.mem.eql(u8, v, "none")) return .off;
    return .on;
}

// The b, i, u, strike of an rPr, the reader after its start:
fn flagsOf(r: *xml.Reader, ns: xml.Ns) !Flags {
    var f: Flags = .{};
    while (try r.child()) |c| {
        if (ns.local(c.name)) |l| {
            if (std.mem.eql(u8, l, "b")) f.b = triOf(c.attrs);
            if (std.mem.eql(u8, l, "i")) f.i = triOf(c.attrs);
            if (std.mem.eql(u8, l, "u")) f.u = triOf(c.attrs);
            if (std.mem.eql(u8, l, "strike")) f.s = triOf(c.attrs);
        }
        _ = try r.skip(c);
    }
    return f;
}

fn headingLevelOfName(name: []const u8) ?u8 {
    if (name.len != 9 or !std.ascii.startsWithIgnoreCase(name, "heading ")) return null;
    const c = name[8];
    return if (c >= '1' and c <= '9') c - '0' else null;
}

fn headingLevelOfId(id: []const u8) ?u8 {
    if (id.len != 8 or !std.ascii.startsWithIgnoreCase(id, "heading")) return null;
    const c = id[7];
    return if (c >= '1' and c <= '9') c - '0' else null;
}

// A start tag without the paragraph ids (they must stay unique):
fn stripIds(a: Allocator, tag: []const u8) ![]const u8 {
    if (tag.len == 0) return "";
    var r = xml.Reader.init(tag);
    const t = r.next() catch return "";
    var out = List.init(a);
    try out.append('<');
    try out.appendSlice(t.name);
    var it = xml.attrs(t.attrs);
    while (it.next()) |at| {
        const l = xml.localName(at.name);
        if (std.mem.eql(u8, l, "paraId") or std.mem.eql(u8, l, "textId")) continue;
        try out.append(' ');
        try out.appendSlice(t.attrs[at.start..at.end]);
    }
    try out.append('>');
    return out.toOwnedSlice();
}

const ppr_order = [_][]const u8{
    "pStyle",          "keepNext",          "keepLines",       "pageBreakBefore",  "framePr",
    "widowControl",    "numPr",             "suppressLineNumbers", "pBdr",         "shd",
    "tabs",            "suppressAutoHyphens", "kinsoku",       "wordWrap",         "overflowPunct",
    "topLinePunct",    "autoSpaceDE",       "autoSpaceDN",     "bidi",             "adjustRightInd",
    "snapToGrid",      "spacing",           "ind",             "contextualSpacing", "mirrorIndents",
    "suppressOverlap", "jc",                "textDirection",   "textAlignment",    "textboxTightWrap",
    "outlineLvl",      "divId",             "cnfStyle",        "rPr",              "sectPr",
    "pPrChange",
};

const rpr_order = [_][]const u8{
    "rStyle",  "rFonts",    "b",          "bCs",             "i",          "iCs",
    "caps",    "smallCaps", "strike",     "dstrike",         "outline",    "shadow",
    "emboss",  "imprint",   "noProof",    "snapToGrid",      "vanish",     "webHidden",
    "color",   "spacing",   "w",          "kern",            "position",   "sz",
    "szCs",    "highlight", "u",          "effect",          "bdr",        "shd",
    "fitText", "vertAlign", "rtl",        "cs",              "em",         "lang",
    "eastAsianLayout", "specVanish", "oMath", "rPrChange",
};

// PARSING document.xml

const Parser = struct {
    d: *Doc,
    r: xml.Reader,
    // The table being read: 1 + its index, its row and cell
    table: u32 = 0,
    row: u16 = 0,
    cell: u16 = 0,

    fn a(self: *Parser) Allocator {
        return self.d.alloc();
    }

    fn document(self: *Parser) Error!void {
        // The root and its namespace prefix:
        while (true) {
            const t = try self.r.next();
            if (t.kind == .eof) return error.NotDocument;
            if (t.kind != .start) continue;
            if (!std.mem.eql(u8, xml.localName(t.name), "document")) return error.NotDocument;
            const p = xml.prefixFor(t.attrs, w_uri) orelse xml.prefixFor(t.attrs, w_uri_strict) orelse return error.NotDocument;
            self.d.ns = .{ .prefix = try self.a().dupe(u8, p) };
            break;
        }
        while (try self.r.child()) |t| {
            if (self.d.ns.is(t.name, "body") and !t.empty) {
                try self.blocks(@intCast(t.start));
            } else _ = try self.r.skip(t);
        }
    }

    // Children of a block container up to its end:
    fn blocks(self: *Parser, container: u32) Error!void {
        const ns = self.d.ns;
        while (try self.r.child()) |t| {
            const l = ns.local(t.name) orelse {
                _ = try self.r.skip(t);
                continue;
            };
            if (std.mem.eql(u8, l, "p")) {
                try self.paragraph(t, container);
            } else if (std.mem.eql(u8, l, "tbl") and !t.empty) {
                try self.tableEl();
            } else if ((std.mem.eql(u8, l, "sdt") or std.mem.eql(u8, l, "customXml")) and !t.empty) {
                // Their content's paragraphs, the properties skipped:
                while (try self.r.child()) |c| {
                    if (ns.is(c.name, "sdtContent") and !c.empty) {
                        try self.blocks(@intCast(c.start));
                    } else if (ns.local(c.name) != null and !std.mem.endsWith(u8, c.name, "Pr") and std.mem.eql(u8, l, "customXml")) {
                        // customXml holds blocks directly:
                        if (ns.is(c.name, "p")) try self.paragraph(c, @intCast(t.start)) else if (ns.is(c.name, "tbl") and !c.empty) try self.tableEl() else _ = try self.r.skip(c);
                    } else _ = try self.r.skip(c);
                }
            } else _ = try self.r.skip(t);
        }
    }

    fn tableEl(self: *Parser) Error!void {
        const ns = self.d.ns;
        const outer = self.table != 0;
        const saved = .{ self.table, self.row, self.cell };
        var grid = std.ArrayList(u32).init(self.a());
        var rows = std.ArrayList(Row).init(self.a());
        if (!outer) {
            try self.d.tables.append(self.a(), .{ .grid = &.{}, .rows = &.{} });
            self.table = @intCast(self.d.tables.items.len);
            self.row = 0;
        }
        const ti = self.table - 1;
        while (try self.r.child()) |t| {
            if (ns.is(t.name, "tblGrid") and !t.empty) {
                while (try self.r.child()) |g| {
                    if (ns.is(g.name, "gridCol")) try grid.append(std.fmt.parseInt(u32, xml.attrLocal(g.attrs, "w") orelse "", 10) catch 0);
                    _ = try self.r.skip(g);
                }
            } else if (ns.is(t.name, "tr") and !t.empty) {
                var cells = std.ArrayList(Cell).init(self.a());
                if (!outer) self.cell = 0;
                try self.rowEl(&cells, outer);
                if (!outer) {
                    try rows.append(.{ .cells = try cells.toOwnedSlice() });
                    self.row += 1;
                }
            } else _ = try self.r.skip(t);
        }
        if (!outer) {
            self.d.tables.items[ti] = .{ .grid = try grid.toOwnedSlice(), .rows = try rows.toOwnedSlice() };
            self.table = 0;
        } else {
            self.table, self.row, self.cell = saved;
        }
    }

    fn rowEl(self: *Parser, cells: *std.ArrayList(Cell), outer: bool) Error!void {
        const ns = self.d.ns;
        while (try self.r.child()) |t| {
            if (ns.is(t.name, "tc") and !t.empty) {
                var cell: Cell = .{};
                // Its properties come first:
                const keep_cell = self.cell;
                var started = false;
                while (try self.r.child()) |c| {
                    if (ns.is(c.name, "tcPr") and !c.empty) {
                        while (try self.r.child()) |pc| {
                            if (ns.is(pc.name, "gridSpan")) cell.span = std.fmt.parseInt(u16, xml.attrLocal(pc.attrs, "val") orelse "", 10) catch 1;
                            if (ns.is(pc.name, "vMerge")) cell.vcont = !std.mem.eql(u8, xml.attrLocal(pc.attrs, "val") orelse "continue", "restart");
                            if (ns.is(pc.name, "tcW")) cell.width = std.fmt.parseInt(u32, xml.attrLocal(pc.attrs, "w") orelse "", 10) catch 0;
                            _ = try self.r.skip(pc);
                        }
                        continue;
                    }
                    started = true;
                    if (ns.is(c.name, "p")) {
                        try self.paragraph(c, @intCast(t.start));
                    } else if (ns.is(c.name, "tbl") and !c.empty) {
                        try self.tableEl();
                    } else if (ns.is(c.name, "sdt") and !c.empty) {
                        while (try self.r.child()) |sc| {
                            if (ns.is(sc.name, "sdtContent") and !sc.empty) try self.blocks(@intCast(t.start)) else _ = try self.r.skip(sc);
                        }
                    } else _ = try self.r.skip(c);
                }
                if (!outer) {
                    if (cell.span == 0) cell.span = 1;
                    try cells.append(cell);
                    self.cell = keep_cell + 1;
                }
            } else if (ns.is(t.name, "sdt") and !t.empty) {
                // Cells in a content control:
                while (try self.r.child()) |c| {
                    if (ns.is(c.name, "sdtContent") and !c.empty) try self.rowEl(cells, outer) else _ = try self.r.skip(c);
                }
            } else _ = try self.r.skip(t);
        }
    }

    fn paragraph(self: *Parser, t: xml.Token, container: u32) Error!void {
        const d = self.d;
        const ga = d.gpa;
        var p: Para = .{
            .start_tag = d.src[t.start..t.end],
            .anchor = @intCast(d.slots.items.len),
            .container = container,
            .table = self.table,
            .row = self.row,
            .cell = self.cell,
        };
        errdefer p.atoms.deinit(ga);
        var end = t.end;
        if (!t.empty) {
            while (try self.r.child()) |c| {
                if (d.ns.is(c.name, "pPr")) {
                    const e = try self.r.skip(c);
                    p.ppr = d.src[c.start..e.end];
                    try self.pprInfo(&p);
                    continue;
                }
                try self.inline_(&p, c, 0);
            }
            end = self.r.pos;
        }
        p.raw = d.src[t.start..end];
        try d.slots.append(self.a(), .{ .start = t.start, .end = end });
        try d.paras.append(ga, p);
    }

    fn pprInfo(self: *Parser, p: *Para) Error!void {
        const ns = self.d.ns;
        var r = xml.Reader.init(p.ppr);
        const top = try r.next();
        if (top.empty) return;
        while (try r.child()) |c| {
            const l = ns.local(c.name) orelse "";
            const v = xml.attrLocal(c.attrs, "val") orelse "";
            if (std.mem.eql(u8, l, "pStyle")) p.style = try xml.decodeAlloc(self.a(), v);
            if (std.mem.eql(u8, l, "pageBreakBefore")) p.page_before = triOf(c.attrs) == .on;
            if (std.mem.eql(u8, l, "numPr") and !c.empty) {
                while (try r.child()) |nc| {
                    const nv = xml.attrLocal(nc.attrs, "val") orelse "";
                    if (ns.is(nc.name, "numId")) p.num_id = std.fmt.parseInt(u32, nv, 10) catch null;
                    if (ns.is(nc.name, "ilvl")) p.ilvl = std.fmt.parseInt(u8, nv, 10) catch 0;
                    _ = try r.skip(nc);
                }
                continue;
            }
            _ = try r.skip(c);
        }
    }

    fn object(self: *Parser, p: *Para, c: u21, raw: []const u8, lab: []const u8, lvl: Level, fmt: u16, wrap: u16) Error!void {
        const d = self.d;
        try d.objects.append(self.a(), .{ .raw = raw, .label = lab, .level = lvl });
        try p.atoms.append(d.gpa, .{ .c = c, .fmt = fmt, .wrap = wrap, .obj = @intCast(d.objects.items.len - 1) });
    }

    // A child of a paragraph or of an inline wrapper:
    fn inline_(self: *Parser, p: *Para, t: xml.Token, wrap: u16) Error!void {
        const d = self.d;
        const ns = d.ns;
        const l = ns.local(t.name) orelse {
            const e = try self.r.skip(t);
            const raw = d.src[t.start..e.end];
            // Math:
            if (std.mem.startsWith(u8, xml.localName(t.name), "oMath")) {
                return self.object(p, c_object, raw, "[math]", .para, 0, wrap);
            }
            return self.object(p, c_hidden, raw, "", .para, 0, wrap);
        };
        if (std.mem.eql(u8, l, "r")) return self.run(p, t, wrap);
        const wrappers = [_][]const u8{ "hyperlink", "ins", "moveTo", "smartTag", "customXml", "fldSimple", "dir", "bdo", "sdt" };
        for (wrappers) |wn| {
            if (std.mem.eql(u8, l, wn) and !t.empty) return self.wrapper(p, t, wrap, std.mem.eql(u8, wn, "hyperlink"));
        }
        const e = try self.r.skip(t);
        try self.object(p, c_hidden, d.src[t.start..e.end], "", .para, 0, wrap);
    }

    fn wrapper(self: *Parser, p: *Para, t: xml.Token, outer: u16, link: bool) Error!void {
        const d = self.d;
        const ns = d.ns;
        const first_atom = p.atoms.items.len;
        const first_obj = d.objects.items.len;
        const is_sdt = ns.is(t.name, "sdt");
        var open_end = t.end;
        var id: u16 = 0;
        var close_start: usize = 0;
        while (try self.r.child()) |c| {
            const cl = ns.local(c.name) orelse "";
            if (id == 0 and std.mem.endsWith(u8, cl, "Pr")) {
                // Its properties go with its start:
                const e = try self.r.skip(c);
                open_end = e.end;
                continue;
            }
            if (is_sdt) {
                if (std.mem.eql(u8, cl, "sdtContent") and !c.empty) {
                    id = try self.newWrap(outer, d.src[t.start..c.end], link);
                    while (try self.r.child()) |sc| try self.inline_(p, sc, id);
                    close_start = self.r.pos - endTagLen(d.src, self.r.pos);
                } else _ = try self.r.skip(c);
                continue;
            }
            if (id == 0) id = try self.newWrap(outer, d.src[t.start..open_end], link);
            try self.inline_(p, c, id);
        }
        const end = self.r.pos;
        var empty = id == 0;
        if (!empty) {
            empty = true;
            for (p.atoms.items[first_atom..]) |at| {
                if (at.wrap == id) empty = false;
            }
        }
        if (empty or (is_sdt and close_start == 0)) {
            // Nothing inside to edit, so kept whole:
            p.atoms.items.len = first_atom;
            d.objects.items.len = first_obj;
            return self.object(p, c_hidden, d.src[t.start..end], "", .para, 0, outer);
        }
        const close = if (is_sdt) d.src[close_start..end] else d.src[end - endTagLen(d.src, end) .. end];
        const w = &d.wraps.items[id];
        w.close = try std.mem.concat(self.a(), u8, &.{ close, d.wraps.items[outer].close });
    }

    fn newWrap(self: *Parser, outer: u16, open: []const u8, link: bool) Error!u16 {
        const d = self.d;
        const o = d.wraps.items[outer];
        try d.wraps.append(self.a(), .{
            .open = try std.mem.concat(self.a(), u8, &.{ o.open, open }),
            .close = "",
            .kind = if (link or o.kind == .link) .link else .other,
        });
        if (d.wraps.items.len > std.math.maxInt(u16)) return error.Unsupported;
        return @intCast(d.wraps.items.len - 1);
    }

    fn run(self: *Parser, p: *Para, t: xml.Token, wrap: u16) Error!void {
        const d = self.d;
        const ns = d.ns;
        const ga = d.gpa;
        if (t.empty) return;
        var fmt: u16 = 0;
        var buf = List.init(d.gpa);
        defer buf.deinit();
        while (try self.r.child()) |c| {
            const l = ns.local(c.name) orelse {
                const e = try self.r.skip(c);
                const raw = d.src[c.start..e.end];
                // mc:AlternateContent and the like:
                try self.object(p, c_object, raw, try self.label(raw), .run, fmt, wrap);
                continue;
            };
            if (std.mem.eql(u8, l, "rPr")) {
                const e = try self.r.skip(c);
                const raw = d.src[c.start..e.end];
                var rr = xml.Reader.init(raw);
                const top = try rr.next();
                const base: Flags = if (top.empty) .{} else try flagsOf(&rr, ns);
                var sf: Flags = .{};
                // The character style, for display:
                if (std.mem.indexOf(u8, raw, "rStyle")) |_| {
                    var r2 = xml.Reader.init(raw);
                    _ = try r2.next();
                    while (try r2.child()) |rc| {
                        if (ns.is(rc.name, "rStyle")) {
                            const id = try xml.decodeAlloc(self.a(), xml.attrLocal(rc.attrs, "val") orelse "");
                            sf = d.styleFlags(id);
                        }
                        _ = try r2.skip(rc);
                    }
                }
                fmt = try d.fmtIndex(.{ .rpr = raw, .base = base, .flags = base, .style = sf });
                continue;
            }
            if (std.mem.eql(u8, l, "t")) {
                if (c.empty) continue;
                const body = try self.r.next();
                var raw: []const u8 = "";
                if (body.kind == .text) {
                    raw = body.text;
                    _ = try self.r.next();
                } else if (body.kind != .end) {
                    _ = try self.r.skip(c);
                }
                buf.clearRetainingCapacity();
                try xml.decode(&buf, raw);
                var i: usize = 0;
                while (i < buf.items.len) {
                    const g = text.glyphAt(buf.items, i);
                    i += g.len;
                    const cp: u21 = if (g.cp < 0x20) ' ' else g.cp;
                    try p.atoms.append(ga, .{ .c = cp, .fmt = fmt, .wrap = wrap });
                }
                continue;
            }
            const e = try self.r.skip(c);
            const raw = d.src[c.start..e.end];
            if (std.mem.eql(u8, l, "tab")) {
                try p.atoms.append(ga, .{ .c = '\t', .fmt = fmt, .wrap = wrap });
            } else if (std.mem.eql(u8, l, "br")) {
                const ty = xml.attrLocal(c.attrs, "type") orelse "";
                const clear = xml.attrLocal(c.attrs, "clear") != null;
                if (std.mem.eql(u8, ty, "page") and !clear) {
                    try p.atoms.append(ga, .{ .c = c_page, .fmt = fmt, .wrap = wrap });
                } else if (ty.len == 0 and !clear) {
                    try p.atoms.append(ga, .{ .c = '\n', .fmt = fmt, .wrap = wrap });
                } else try self.object(p, c_object, raw, "\u{21B5}", .run, fmt, wrap);
            } else if (std.mem.eql(u8, l, "cr")) {
                try self.object(p, c_object, raw, "\u{21B5}", .run, fmt, wrap);
            } else if (std.mem.eql(u8, l, "noBreakHyphen")) {
                try self.object(p, c_object, raw, "-", .run, fmt, wrap);
            } else if (std.mem.eql(u8, l, "ptab")) {
                try self.object(p, c_object, raw, " ", .run, fmt, wrap);
            } else if (std.mem.eql(u8, l, "sym")) {
                try self.object(p, c_object, raw, try self.symLabel(c.attrs), .run, fmt, wrap);
            } else if (std.mem.eql(u8, l, "drawing") or std.mem.eql(u8, l, "pict") or std.mem.eql(u8, l, "object")) {
                try self.object(p, c_object, raw, try self.label(raw), .run, fmt, wrap);
            } else if (std.mem.eql(u8, l, "footnoteReference") or std.mem.eql(u8, l, "endnoteReference")) {
                const id = xml.attrLocal(c.attrs, "id") orelse "";
                try self.object(p, c_object, raw, try std.fmt.allocPrint(self.a(), "[{s}{s}]", .{ if (l[0] == 'f') "^" else "^e", id }), .run, fmt, wrap);
            } else if (std.mem.eql(u8, l, "lastRenderedPageBreak")) {
                try self.object(p, c_hidden, raw, "", .run, fmt, wrap);
                d.objects.items[d.objects.items.len - 1].page_hint = true;
                d.page_hints = true;
            } else {
                // Field codes, soft hyphens, comment marks and others:
                try self.object(p, c_hidden, raw, "", .run, fmt, wrap);
            }
        }
    }

    fn symLabel(self: *Parser, attrs: []const u8) Error![]const u8 {
        const hex = xml.attrLocal(attrs, "char") orelse return "?";
        var cp = std.fmt.parseInt(u21, hex, 16) catch return "?";
        if (cp >= 0xF000 and cp <= 0xF0FF) cp -= 0xF000;
        if (cp < 0x20) return "?";
        var b: [4]u8 = undefined;
        return self.a().dupe(u8, text.encode(cp, &b));
    }

    // What a drawing or embedded object shows:
    fn label(self: *Parser, raw: []const u8) Error![]const u8 {
        var r = xml.Reader.init(raw);
        var name: []const u8 = "";
        var file: []const u8 = "";
        var kind: []const u8 = "picture";
        var has_image = false;
        while (true) {
            const t = r.next() catch break;
            if (t.kind == .eof) break;
            if (t.kind != .start) continue;
            const l = xml.localName(t.name);
            if (std.mem.eql(u8, l, "docPr") and name.len == 0) {
                name = xml.attr(t.attrs, "descr") orelse "";
                if (name.len == 0) name = xml.attr(t.attrs, "name") orelse "";
            } else if (std.mem.eql(u8, l, "blip") or std.mem.eql(u8, l, "imagedata")) {
                has_image = true;
                const id = xml.attrLocal(t.attrs, "embed") orelse xml.attrLocal(t.attrs, "id") orelse "";
                if (package.relById(self.d.rels, id)) |rel| {
                    const s = std.mem.lastIndexOfScalar(u8, rel.target, '/');
                    file = if (s) |x| rel.target[x + 1 ..] else rel.target;
                }
            } else if (std.mem.eql(u8, l, "chart")) {
                kind = "chart";
            } else if (std.mem.eql(u8, l, "txbx") or std.mem.eql(u8, l, "textbox")) {
                if (!has_image) kind = "text box";
            }
            if (file.len > 0) break;
        }
        if (!has_image and std.mem.eql(u8, kind, "picture")) kind = "drawing";
        const shown = if (file.len > 0) file else name;
        if (shown.len == 0) return std.fmt.allocPrint(self.a(), "[{s}]", .{kind});
        const dec = try xml.decodeAlloc(self.a(), shown);
        return std.fmt.allocPrint(self.a(), "[{s}: {s}]", .{ kind, dec });
    }
};

// The length of the end tag that ends at pos:
fn endTagLen(src: []const u8, pos: usize) usize {
    const lt = std.mem.lastIndexOfScalar(u8, src[0..pos], '<') orelse return 0;
    return pos - lt;
}

// BLANK DOCUMENT

fn blankPackage(gpa: Allocator, document: []const u8) Error!Package {
    var pkg = Package.initEmpty(gpa);
    errdefer pkg.deinit();
    try pkg.put("[Content_Types].xml", blank_types);
    try pkg.put("_rels/.rels", blank_rels);
    try pkg.put("word/document.xml", document);
    try pkg.put("word/_rels/document.xml.rels", blank_doc_rels);
    try pkg.put("word/styles.xml", blank_styles);
    return pkg;
}

const blank_types =
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n" ++
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" ++
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" ++
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" ++
    "<Override PartName=\"/word/document.xml\" ContentType=\"" ++ ct_main ++ "\"/>" ++
    "<Override PartName=\"/word/styles.xml\" ContentType=\"" ++ ct_styles ++ "\"/>" ++
    "</Types>";

const blank_rels =
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n" ++
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" ++
    "<Relationship Id=\"rId1\" Type=\"" ++ rel_uri ++ "/officeDocument\" Target=\"word/document.xml\"/>" ++
    "</Relationships>";

const blank_doc_rels =
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n" ++
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" ++
    "<Relationship Id=\"rId1\" Type=\"" ++ rel_uri ++ "/styles\" Target=\"styles.xml\"/>" ++
    "</Relationships>";

const blank_document =
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n" ++
    "<w:document xmlns:w=\"" ++ w_uri ++ "\" xmlns:r=\"" ++ rel_uri ++ "\"><w:body><w:p/>" ++
    "<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"708\" w:footer=\"708\" w:gutter=\"0\"/></w:sectPr>" ++
    "</w:body></w:document>";

fn blankHeading(comptime id: []const u8, comptime name: []const u8, comptime outline: []const u8, comptime size: []const u8) []const u8 {
    return "<w:style w:type=\"paragraph\" w:styleId=\"" ++ id ++ "\"><w:name w:val=\"" ++ name ++ "\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/>" ++
        "<w:pPr><w:keepNext/><w:spacing w:before=\"240\" w:after=\"60\"/>" ++ outline ++ "</w:pPr><w:rPr><w:b/><w:sz w:val=\"" ++ size ++ "\"/></w:rPr></w:style>";
}

const blank_styles =
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n" ++
    "<w:styles xmlns:w=\"" ++ w_uri ++ "\">" ++
    "<w:docDefaults><w:rPrDefault><w:rPr><w:sz w:val=\"22\"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after=\"120\"/></w:pPr></w:pPrDefault></w:docDefaults>" ++
    "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/><w:qFormat/></w:style>" ++
    blankHeading("Title", "Title", "", "56") ++
    blankHeading("Heading1", "heading 1", "<w:outlineLvl w:val=\"0\"/>", "32") ++
    blankHeading("Heading2", "heading 2", "<w:outlineLvl w:val=\"1\"/>", "26") ++
    blankHeading("Heading3", "heading 3", "<w:outlineLvl w:val=\"2\"/>", "24") ++
    "<w:style w:type=\"paragraph\" w:styleId=\"ListParagraph\"><w:name w:val=\"List Paragraph\"/><w:basedOn w:val=\"Normal\"/><w:qFormat/><w:pPr><w:ind w:left=\"720\"/><w:contextualSpacing/></w:pPr></w:style>" ++
    "<w:style w:type=\"character\" w:styleId=\"Hyperlink\"><w:name w:val=\"Hyperlink\"/><w:rPr><w:color w:val=\"0563C1\"/><w:u w:val=\"single\"/></w:rPr></w:style>" ++
    "</w:styles>";

// TESTS

const test_doc =
    "<?xml version=\"1.0\"?><w:document xmlns:w=\"" ++ w_uri ++ "\" xmlns:r=\"" ++ rel_uri ++ "\"><w:body>" ++
    "<w:p w14:paraId=\"1\"><w:pPr><w:pStyle w:val=\"Heading1\"/></w:pPr><w:r><w:t>Title here</w:t></w:r></w:p>" ++
    "<w:p><w:r><w:rPr><w:b/></w:rPr><w:t xml:space=\"preserve\">Bold </w:t></w:r><w:r><w:t>plain</w:t></w:r>" ++
    "<w:bookmarkStart w:id=\"0\" w:name=\"x\"/><w:hyperlink r:id=\"rId9\"><w:r><w:t>link</w:t></w:r></w:hyperlink><w:bookmarkEnd w:id=\"0\"/></w:p>" ++
    "<w:tbl><w:tblGrid><w:gridCol w:w=\"2000\"/><w:gridCol w:w=\"3000\"/></w:tblGrid><w:tr><w:tc><w:p><w:r><w:t>a</w:t></w:r></w:p></w:tc>" ++
    "<w:tc><w:p><w:r><w:t>b</w:t></w:r></w:p></w:tc></w:tr></w:tbl>" ++
    "<w:p><w:r><w:drawing><wp:docPr name=\"Pic 1\"/></w:drawing></w:r><w:r><w:br w:type=\"page\"/></w:r></w:p>" ++
    "<w:sectPr/></w:body></w:document>";

fn testDoc(gpa: Allocator) !*Doc {
    return Doc.fromPackage(gpa, try blankPackage(gpa, test_doc));
}

fn paraText(d: *Doc, pi: usize, buf: []u8) []const u8 {
    var w: usize = 0;
    for (d.paras.items[pi].atoms.items) |a| {
        var b: [4]u8 = undefined;
        const s = d.atomText(a, &b);
        @memcpy(buf[w..][0..s.len], s);
        w += s.len;
    }
    return buf[0..w];
}

test "read structure" {
    const gpa = std.testing.allocator;
    const d = try testDoc(gpa);
    defer d.destroy();
    try std.testing.expectEqual(@as(usize, 5), d.paras.items.len);
    var b: [128]u8 = undefined;
    try std.testing.expectEqualStrings("Title here", paraText(d, 0, &b));
    try std.testing.expectEqual(StyleKind.heading, d.styleClass(d.paras.items[0].style).kind);
    try std.testing.expectEqualStrings("Bold plainlink", paraText(d, 1, &b));
    try std.testing.expectEqual(Tri.on, d.shown(&d.paras.items[1], d.paras.items[1].atoms.items[0]).b);
    try std.testing.expectEqual(@as(u32, 1), d.paras.items[2].table);
    try std.testing.expectEqual(@as(u16, 1), d.paras.items[3].cell);
    try std.testing.expectEqualStrings("[drawing: Pic 1]\x0c", paraText(d, 4, &b));
    try std.testing.expectEqual(@as(usize, 2), d.tables.items[0].grid.len);
    // Unchanged: byte for byte
    const out = try d.serialize(gpa);
    defer gpa.free(out);
    try std.testing.expectEqualStrings(test_doc, out);
}

test "edit and serialize" {
    const gpa = std.testing.allocator;
    const d = try testDoc(gpa);
    defer d.destroy();
    // "Bold plainlink": type in the middle, split, bold a word:
    try d.insertText(1, 5, "very ", d.paras.items[1].atoms.items[0].fmt);
    try d.splitPara(1, 10);
    _ = try d.toggle(2, 0, 5, .bold);
    try d.setStyle(0, .title);
    const out = try d.serialize(gpa);
    defer gpa.free(out);
    try std.testing.expect(std.mem.indexOf(u8, out, "<w:pStyle w:val=\"Title\"/>") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "<w:t xml:space=\"preserve\">Bold very </w:t>") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "<w:r><w:rPr><w:b/></w:rPr><w:t xml:space=\"preserve\">plain</w:t></w:r>") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "<w:hyperlink r:id=\"rId9\"><w:r><w:t xml:space=\"preserve\">link</w:t></w:r></w:hyperlink>") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "<w:bookmarkStart w:id=\"0\" w:name=\"x\"/>") != null);
    // The table and the drawing untouched:
    try std.testing.expect(std.mem.indexOf(u8, out, "<w:drawing><wp:docPr name=\"Pic 1\"/></w:drawing>") != null);
    // Deleting over the bookmark keeps it, joining works:
    d.deleteRange(2, 0, d.paras.items[2].len());
    try d.joinNext(1);
    try std.testing.expectEqual(@as(usize, 5), d.paras.items.len);
    var b: [128]u8 = undefined;
    try std.testing.expectEqualStrings("Bold very ", paraText(d, 1, &b));
    try std.testing.expect(!d.canJoin(1));
}

test "lists" {
    const gpa = std.testing.allocator;
    const d = try testDoc(gpa);
    defer d.destroy();
    try d.setStyle(1, .bullets);
    try d.setStyle(4, .heading2);
    try std.testing.expect(std.mem.indexOf(u8, d.paras.items[4].ppr, "numPr") == null);
    try std.testing.expect(d.numbering(&d.paras.items[4]) == null);
    try d.setStyle(4, .numbers);
    try d.setStyle(4, .numbers);
    var nb = Numberer.init(gpa);
    defer nb.deinit();
    var mb: [32]u8 = undefined;
    try std.testing.expectEqualStrings("\u{2022}", (try nb.marker(d, &d.paras.items[1], &mb)).?);
    try std.testing.expectEqualStrings("1.", (try nb.marker(d, &d.paras.items[4], &mb)).?);
    try d.setStyle(0, .normal);
    try std.testing.expectEqualStrings("", d.paras.items[0].ppr);
    try d.setStyle(1, .normal);
    try std.testing.expect(d.numbering(&d.paras.items[1]) == null);
    try std.testing.expect(std.mem.indexOf(u8, d.paras.items[1].ppr, "numPr") == null);
    try d.setStyle(1, .bullets);
    try d.setStyle(4, .heading2);
    try std.testing.expect(std.mem.indexOf(u8, d.paras.items[4].ppr, "numPr") == null);
    try std.testing.expect(d.numbering(&d.paras.items[4]) == null);
    try d.setStyle(4, .numbers);
    const bytes = try d.save(gpa);
    defer gpa.free(bytes);
    var p = try Package.open(gpa, bytes);
    defer p.deinit();
    const num = (try p.read("word/numbering.xml")).?;
    try std.testing.expect(std.mem.indexOf(u8, num, "<w:num w:numId=\"2\">") != null);
    const ct = (try p.read("[Content_Types].xml")).?;
    try std.testing.expect(std.mem.indexOf(u8, ct, "numbering+xml") != null);
}

test "plain text" {
    const gpa = std.testing.allocator;
    const d = try Doc.fromText(gpa, "one\r\ntwo\r\n\r\nfour\r\n");
    defer d.destroy();
    try std.testing.expectEqual(@as(usize, 4), d.paras.items.len);
    const t = try d.plainText(gpa);
    defer gpa.free(t);
    try std.testing.expectEqualStrings("one\r\ntwo\r\n\r\nfour\r\n", t);
    const bytes = try d.save(gpa);
    defer gpa.free(bytes);
    const e = try Doc.open(gpa, bytes);
    defer e.destroy();
    try std.testing.expectEqual(@as(usize, 4), e.paras.items.len);
}
