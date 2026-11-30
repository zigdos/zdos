// XML tokens and escaping
const std = @import("std");

pub const Error = error{BadXml};

pub const Kind = enum { start, end, text, cdata, comment, pi, doctype, eof };

pub const Token = struct {
    kind: Kind,
    // The token's bytes in the buffer:
    start: usize,
    end: usize,
    // start, end, pi:
    name: []const u8 = "",
    // A start tag's attributes, raw:
    attrs: []const u8 = "",
    // <x/>
    empty: bool = false,
    // text and cdata: the body, entities not decoded
    text: []const u8 = "",
};

pub const Reader = struct {
    buf: []const u8,
    pos: usize = 0,

    pub fn init(buf: []const u8) Reader {
        return .{ .buf = buf };
    }

    pub fn next(self: *Reader) Error!Token {
        const b = self.buf;
        const at = self.pos;
        if (at >= b.len) return .{ .kind = .eof, .start = at, .end = at };
        if (b[at] != '<') {
            const lt = std.mem.indexOfScalarPos(u8, b, at, '<') orelse b.len;
            self.pos = lt;
            return .{ .kind = .text, .start = at, .end = lt, .text = b[at..lt] };
        }
        if (std.mem.startsWith(u8, b[at..], "<!--")) {
            const e = std.mem.indexOfPos(u8, b, at + 4, "-->") orelse return error.BadXml;
            self.pos = e + 3;
            return .{ .kind = .comment, .start = at, .end = e + 3, .text = b[at + 4 .. e] };
        }
        if (std.mem.startsWith(u8, b[at..], "<![CDATA[")) {
            const e = std.mem.indexOfPos(u8, b, at + 9, "]]>") orelse return error.BadXml;
            self.pos = e + 3;
            return .{ .kind = .cdata, .start = at, .end = e + 3, .text = b[at + 9 .. e] };
        }
        if (std.mem.startsWith(u8, b[at..], "<?")) {
            const e = std.mem.indexOfPos(u8, b, at + 2, "?>") orelse return error.BadXml;
            self.pos = e + 2;
            return .{ .kind = .pi, .start = at, .end = e + 2, .name = nameAt(b, at + 2) };
        }
        if (std.mem.startsWith(u8, b[at..], "<!")) {
            // A DOCTYPE, its internal subset in brackets:
            var i = at + 2;
            var depth: usize = 0;
            while (i < b.len) : (i += 1) {
                switch (b[i]) {
                    '[' => depth += 1,
                    ']' => depth -|= 1,
                    '>' => if (depth == 0) break,
                    else => {},
                }
            }
            if (i >= b.len) return error.BadXml;
            self.pos = i + 1;
            return .{ .kind = .doctype, .start = at, .end = i + 1 };
        }
        if (at + 1 < b.len and b[at + 1] == '/') {
            const gt = std.mem.indexOfScalarPos(u8, b, at, '>') orelse return error.BadXml;
            self.pos = gt + 1;
            const name = std.mem.trim(u8, b[at + 2 .. gt], " \t\r\n");
            return .{ .kind = .end, .start = at, .end = gt + 1, .name = name };
        }
        const name = nameAt(b, at + 1);
        if (name.len == 0) return error.BadXml;
        // The tag's end, outside quoted values:
        var i = at + 1 + name.len;
        var quote: u8 = 0;
        while (i < b.len) : (i += 1) {
            const c = b[i];
            if (quote != 0) {
                if (c == quote) quote = 0;
            } else if (c == '"' or c == '\'') {
                quote = c;
            } else if (c == '>') break;
        }
        if (i >= b.len) return error.BadXml;
        const empty = b[i - 1] == '/';
        const attrs_end = if (empty) i - 1 else i;
        self.pos = i + 1;
        return .{
            .kind = .start,
            .start = at,
            .end = i + 1,
            .name = name,
            .attrs = b[at + 1 + name.len .. attrs_end],
            .empty = empty,
        };
    }

    // After start tag t: on to its end tag, which is returned
    // (t itself if it was empty)
    pub fn skip(self: *Reader, t: Token) Error!Token {
        if (t.kind != .start or t.empty) return t;
        var depth: usize = 1;
        while (true) {
            const n = try self.next();
            switch (n.kind) {
                .start => if (!n.empty) {
                    depth += 1;
                },
                .end => {
                    depth -= 1;
                    if (depth == 0) return n;
                },
                .eof => return error.BadXml,
                else => {},
            }
        }
    }

    // The next start tag at this level or the parent's end:
    // null at the end of the parent
    pub fn child(self: *Reader) Error!?Token {
        while (true) {
            const t = try self.next();
            switch (t.kind) {
                .start => return t,
                .end, .eof => return null,
                else => {},
            }
        }
    }
};

fn isNameChar(c: u8) bool {
    return switch (c) {
        ' ', '\t', '\r', '\n', '/', '>', '=', '"', '\'', '<' => false,
        else => true,
    };
}

fn nameAt(b: []const u8, at: usize) []const u8 {
    var i = at;
    while (i < b.len and isNameChar(b[i])) i += 1;
    return b[at..i];
}

// ATTRIBUTES

pub const Attr = struct {
    name: []const u8,
    // Without the quotes; entities not decoded:
    raw: []const u8,
    // The whole attribute, name to closing quote:
    start: usize,
    end: usize,
};

pub const AttrIter = struct {
    s: []const u8,
    i: usize = 0,

    pub fn next(self: *AttrIter) ?Attr {
        const s = self.s;
        var i = self.i;
        while (i < s.len and std.ascii.isWhitespace(s[i])) i += 1;
        if (i >= s.len) return null;
        const ns = i;
        while (i < s.len and isNameChar(s[i])) i += 1;
        const name = s[ns..i];
        if (name.len == 0) return null;
        while (i < s.len and std.ascii.isWhitespace(s[i])) i += 1;
        if (i >= s.len or s[i] != '=') {
            self.i = i;
            return .{ .name = name, .raw = "", .start = ns, .end = i };
        }
        i += 1;
        while (i < s.len and std.ascii.isWhitespace(s[i])) i += 1;
        if (i >= s.len or (s[i] != '"' and s[i] != '\'')) return null;
        const q = s[i];
        const vs = i + 1;
        const ve = std.mem.indexOfScalarPos(u8, s, vs, q) orelse return null;
        self.i = ve + 1;
        return .{ .name = name, .raw = s[vs..ve], .start = ns, .end = ve + 1 };
    }
};

pub fn attrs(raw: []const u8) AttrIter {
    return .{ .s = raw };
}

// An attribute's raw value by its name as written:
pub fn attr(raw: []const u8, name: []const u8) ?[]const u8 {
    var it = attrs(raw);
    while (it.next()) |a| {
        if (std.mem.eql(u8, a.name, name)) return a.raw;
    }
    return null;
}

// By local name, whatever its prefix:
pub fn attrLocal(raw: []const u8, local: []const u8) ?[]const u8 {
    var it = attrs(raw);
    while (it.next()) |a| {
        if (std.mem.eql(u8, localName(a.name), local)) return a.raw;
    }
    return null;
}

// NAMES AND NAMESPACES

pub fn localName(name: []const u8) []const u8 {
    const c = std.mem.indexOfScalar(u8, name, ':') orelse return name;
    return name[c + 1 ..];
}

// The prefix declared for uri in a start tag's attributes
// ("" for the default namespace):
pub fn prefixFor(raw_attrs: []const u8, uri: []const u8) ?[]const u8 {
    var it = attrs(raw_attrs);
    while (it.next()) |a| {
        if (!std.mem.eql(u8, a.raw, uri)) continue;
        if (std.mem.eql(u8, a.name, "xmlns")) return "";
        if (std.mem.startsWith(u8, a.name, "xmlns:")) return a.name[6..];
    }
    return null;
}

// Names in one namespace, by the prefix the part uses:
pub const Ns = struct {
    prefix: []const u8,

    pub fn is(self: Ns, name: []const u8, want: []const u8) bool {
        const p = self.prefix;
        if (p.len == 0) return std.mem.eql(u8, name, want);
        return name.len == p.len + 1 + want.len and std.mem.startsWith(u8, name, p) and
            name[p.len] == ':' and std.mem.endsWith(u8, name, want);
    }

    // The local name if name is in the namespace:
    pub fn local(self: Ns, name: []const u8) ?[]const u8 {
        const p = self.prefix;
        if (p.len == 0) return if (std.mem.indexOfScalar(u8, name, ':') == null) name else null;
        if (name.len > p.len + 1 and std.mem.startsWith(u8, name, p) and name[p.len] == ':') return name[p.len + 1 ..];
        return null;
    }

    // "prefix:local" or "local", into buf:
    pub fn q(self: Ns, buf: []u8, local_name: []const u8) []const u8 {
        if (self.prefix.len == 0) return std.fmt.bufPrint(buf, "{s}", .{local_name}) catch local_name;
        return std.fmt.bufPrint(buf, "{s}:{s}", .{ self.prefix, local_name }) catch local_name;
    }
};

// ENTITIES

fn entity(s: []const u8, out: *[4]u8) ?[]const u8 {
    if (std.mem.eql(u8, s, "lt")) return "<";
    if (std.mem.eql(u8, s, "gt")) return ">";
    if (std.mem.eql(u8, s, "amp")) return "&";
    if (std.mem.eql(u8, s, "quot")) return "\"";
    if (std.mem.eql(u8, s, "apos")) return "'";
    if (s.len < 2 or s[0] != '#') return null;
    const cp = if (s[1] == 'x' or s[1] == 'X')
        std.fmt.parseInt(u21, s[2..], 16) catch return null
    else
        std.fmt.parseInt(u21, s[1..], 10) catch return null;
    const n = std.unicode.utf8Encode(cp, out) catch return null;
    return out[0..n];
}

// Raw text or an attribute's value, entities decoded:
pub fn decode(list: *std.ArrayList(u8), raw: []const u8) !void {
    var i: usize = 0;
    while (i < raw.len) {
        const amp = std.mem.indexOfScalarPos(u8, raw, i, '&') orelse {
            try list.appendSlice(raw[i..]);
            return;
        };
        try list.appendSlice(raw[i..amp]);
        const semi = std.mem.indexOfScalarPos(u8, raw, amp, ';');
        var buf: [4]u8 = undefined;
        if (semi != null and semi.? - amp <= 10) {
            if (entity(raw[amp + 1 .. semi.?], &buf)) |e| {
                try list.appendSlice(e);
                i = semi.? + 1;
                continue;
            }
        }
        try list.append('&');
        i = amp + 1;
    }
}

// The raw value itself when it has no entities:
pub fn decodeAlloc(a: std.mem.Allocator, raw: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, raw, '&') == null) return raw;
    var list = std.ArrayList(u8).init(a);
    try decode(&list, raw);
    return list.toOwnedSlice();
}

// Text decoded into buf; null if it doesn't fit:
pub fn decodeBuf(buf: []u8, raw: []const u8) ?[]const u8 {
    var fba = std.heap.FixedBufferAllocator.init(buf);
    var list = std.ArrayList(u8).init(fba.allocator());
    decode(&list, raw) catch return null;
    return list.items;
}

// ESCAPING

// Characters XML 1.0 doesn't allow are left out:
fn allowed(c: u8) bool {
    return c >= 0x20 or c == '\t' or c == '\n' or c == '\r';
}

pub fn escapeText(list: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try list.appendSlice("&amp;"),
            '<' => try list.appendSlice("&lt;"),
            '>' => try list.appendSlice("&gt;"),
            else => if (allowed(c)) try list.append(c),
        }
    }
}

pub fn escapeAttr(list: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try list.appendSlice("&amp;"),
            '<' => try list.appendSlice("&lt;"),
            '>' => try list.appendSlice("&gt;"),
            '"' => try list.appendSlice("&quot;"),
            '\t' => try list.appendSlice("&#9;"),
            '\n' => try list.appendSlice("&#10;"),
            '\r' => try list.appendSlice("&#13;"),
            else => if (allowed(c)) try list.append(c),
        }
    }
}

// Attributes raw, one replaced or added (value escaped);
// null value: removed
pub fn setAttr(list: *std.ArrayList(u8), raw: []const u8, name: []const u8, value: ?[]const u8) !void {
    var it = attrs(raw);
    var last: usize = 0;
    var done = false;
    while (it.next()) |a| {
        if (!std.mem.eql(u8, a.name, name)) continue;
        // Up to the attribute, with the space before it:
        var from = a.start;
        while (from > last and std.ascii.isWhitespace(raw[from - 1])) from -= 1;
        try list.appendSlice(raw[last..from]);
        if (value) |v| {
            try list.append(' ');
            try list.appendSlice(name);
            try list.appendSlice("=\"");
            try escapeAttr(list, v);
            try list.append('"');
        }
        last = a.end;
        done = true;
    }
    // The tail, spaces before /> kept:
    var tail_end = raw.len;
    while (tail_end > last and std.ascii.isWhitespace(raw[tail_end - 1])) tail_end -= 1;
    try list.appendSlice(raw[last..tail_end]);
    if (!done) if (value) |v| {
        try list.append(' ');
        try list.appendSlice(name);
        try list.appendSlice("=\"");
        try escapeAttr(list, v);
        try list.append('"');
    };
    try list.appendSlice(raw[tail_end..]);
}

// TESTS

test "tokens" {
    const doc =
        \\<?xml version="1.0"?><!-- c --><a x="1" y='a>b'><b/>t&amp;x<![CDATA[<z>]]></a>
    ;
    var r = Reader.init(doc);
    try std.testing.expectEqual(Kind.pi, (try r.next()).kind);
    try std.testing.expectEqual(Kind.comment, (try r.next()).kind);
    const a = try r.next();
    try std.testing.expectEqualStrings("a", a.name);
    try std.testing.expectEqualStrings("a>b", attr(a.attrs, "y").?);
    const b = try r.next();
    try std.testing.expect(b.empty);
    const t = try r.next();
    try std.testing.expectEqualStrings("t&amp;x", t.text);
    var list = std.ArrayList(u8).init(std.testing.allocator);
    defer list.deinit();
    try decode(&list, t.text);
    try std.testing.expectEqualStrings("t&x", list.items);
    const cd = try r.next();
    try std.testing.expectEqualStrings("<z>", cd.text);
    try std.testing.expectEqual(Kind.end, (try r.next()).kind);
    try std.testing.expectEqual(Kind.eof, (try r.next()).kind);
}

test "skip and namespaces" {
    const doc = "<w:document xmlns:w=\"urn:w\"><w:body><w:p><w:r/></w:p><w:p/></w:body></w:document>";
    var r = Reader.init(doc);
    const root = try r.next();
    const ns = Ns{ .prefix = prefixFor(root.attrs, "urn:w").? };
    try std.testing.expectEqualStrings("w", ns.prefix);
    const body = (try r.child()).?;
    try std.testing.expect(ns.is(body.name, "body"));
    const p = (try r.child()).?;
    const pe = try r.skip(p);
    try std.testing.expectEqualStrings("</w:p>", doc[pe.start..pe.end]);
    const p2 = (try r.child()).?;
    try std.testing.expect(p2.empty);
    try std.testing.expect((try r.child()) == null);
}

test "entities and escaping" {
    var list = std.ArrayList(u8).init(std.testing.allocator);
    defer list.deinit();
    try decode(&list, "&#65;&#x42;&lt;&bogus;&");
    try std.testing.expectEqualStrings("AB<&bogus;&", list.items);
    list.clearRetainingCapacity();
    try escapeAttr(&list, "a\"<&\x01");
    try std.testing.expectEqualStrings("a&quot;&lt;&amp;", list.items);
    list.clearRetainingCapacity();
    try setAttr(&list, " a=\"1\" b=\"2\"", "a", "x");
    try std.testing.expectEqualStrings(" a=\"x\" b=\"2\"", list.items);
    list.clearRetainingCapacity();
    try setAttr(&list, " a=\"1\" ", "c", "3");
    try std.testing.expectEqualStrings(" a=\"1\" c=\"3\" ", list.items);
    list.clearRetainingCapacity();
    try setAttr(&list, " a=\"1\" b=\"2\"", "a", null);
    try std.testing.expectEqualStrings(" b=\"2\"", list.items);
}
