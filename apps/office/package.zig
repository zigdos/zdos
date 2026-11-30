// Packages (ECMA-376 part 2)
const std = @import("std");
const xml = @import("xml.zig");

pub const Error = error{ BadZip, Unsupported, OutOfMemory };

pub const Part = struct {
    name: []const u8,
    method: u16,
    flags: u16,
    time: u16,
    date: u16,
    crc: u32,
    size: u32,
    // As in the archive (compressed):
    raw: []const u8,
    // New contents, written instead of raw:
    data: ?[]const u8 = null,
    removed: bool = false,
    // From the archive's central directory:
    ext_attr: u32 = 0,
    made_by: u16 = 20,
};

fn rd16(b: []const u8, at: usize) u16 {
    return std.mem.readInt(u16, b[at..][0..2], .little);
}

fn rd32(b: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, b[at..][0..4], .little);
}

pub const Package = struct {
    arena: std.heap.ArenaAllocator,
    parts: std.ArrayListUnmanaged(Part) = .{},
    // DOS time and date for new parts:
    time: u16 = 0,
    date: u16 = 0x0021,

    pub fn initEmpty(gpa: std.mem.Allocator) Package {
        return .{ .arena = std.heap.ArenaAllocator.init(gpa) };
    }

    // The bytes must outlive the package
    pub fn open(gpa: std.mem.Allocator, bytes: []const u8) Error!Package {
        var p = initEmpty(gpa);
        errdefer p.deinit();
        if (bytes.len < 22) return error.BadZip;
        // The end record, maybe behind a comment:
        var e: usize = bytes.len - 22;
        while (true) : (e -= 1) {
            if (rd32(bytes, e) == 0x06054b50) break;
            if (e == 0 or bytes.len - e > 22 + 65535) return error.BadZip;
        }
        const count = rd16(bytes, e + 10);
        const cd_size = rd32(bytes, e + 12);
        const cd_at = rd32(bytes, e + 16);
        if (count == 0xFFFF or cd_at == 0xFFFFFFFF) return error.Unsupported; // ZIP64
        if (@as(u64, cd_at) + cd_size > bytes.len) return error.BadZip;
        const a = p.arena.allocator();
        var at: usize = cd_at;
        for (0..count) |_| {
            if (at + 46 > bytes.len or rd32(bytes, at) != 0x02014b50) return error.BadZip;
            const flags = rd16(bytes, at + 8);
            const method = rd16(bytes, at + 10);
            const csize = rd32(bytes, at + 20);
            const usize_ = rd32(bytes, at + 24);
            const nlen = rd16(bytes, at + 28);
            const xlen = rd16(bytes, at + 30);
            const clen = rd16(bytes, at + 32);
            const local = rd32(bytes, at + 42);
            if (at + 46 + nlen > bytes.len) return error.BadZip;
            const name = bytes[at + 46 ..][0..nlen];
            if (flags & 1 != 0) return error.Unsupported; // encrypted
            if (csize == 0xFFFFFFFF or usize_ == 0xFFFFFFFF or local == 0xFFFFFFFF) return error.Unsupported;
            if (@as(u64, local) + 30 > bytes.len or rd32(bytes, local) != 0x04034b50) return error.BadZip;
            const data_at = @as(u64, local) + 30 + rd16(bytes, local + 26) + rd16(bytes, local + 28);
            if (data_at + csize > bytes.len) return error.BadZip;
            try p.parts.append(a, .{
                .name = name,
                .method = method,
                .flags = flags,
                .time = rd16(bytes, at + 12),
                .date = rd16(bytes, at + 14),
                .crc = rd32(bytes, at + 16),
                .size = usize_,
                .raw = bytes[@intCast(data_at)..][0..csize],
                .ext_attr = rd32(bytes, at + 38),
                .made_by = rd16(bytes, at + 4),
            });
            at += 46 + @as(usize, nlen) + xlen + clen;
        }
        return p;
    }

    pub fn deinit(self: *Package) void {
        self.arena.deinit();
    }

    pub fn allocator(self: *Package) std.mem.Allocator {
        return self.arena.allocator();
    }

    // Part names are without the leading slash, matched
    // regardless of case
    pub fn find(self: *Package, name: []const u8) ?*Part {
        const n = if (name.len > 0 and name[0] == '/') name[1..] else name;
        for (self.parts.items) |*part| {
            if (!part.removed and std.ascii.eqlIgnoreCase(part.name, n)) return part;
        }
        return null;
    }

    // The contents (owned by the package); null: no such part
    pub fn read(self: *Package, name: []const u8) Error!?[]const u8 {
        const part = self.find(name) orelse return null;
        return try self.contents(part);
    }

    pub fn contents(self: *Package, part: *Part) Error![]const u8 {
        if (part.data) |d| return d;
        const out = switch (part.method) {
            0 => part.raw,
            8 => try inflate(self.arena.allocator(), part.raw, part.size),
            else => return error.Unsupported,
        };
        if (std.hash.Crc32.hash(out) != part.crc) return error.BadZip;
        return out;
    }

    // Replaced or added; data is copied
    pub fn put(self: *Package, name: []const u8, data: []const u8) Error!void {
        const a = self.arena.allocator();
        const copy = try a.dupe(u8, data);
        if (self.find(name)) |part| {
            part.data = copy;
            return;
        }
        const n = if (name.len > 0 and name[0] == '/') name[1..] else name;
        try self.parts.append(a, .{
            .name = try a.dupe(u8, n),
            .method = 8,
            .flags = 0,
            .time = self.time,
            .date = self.date,
            .crc = 0,
            .size = 0,
            .raw = "",
            .data = copy,
        });
    }

    pub fn remove(self: *Package, name: []const u8) void {
        if (self.find(name)) |part| part.removed = true;
    }

    // The archive, in gpa's memory:
    pub fn write(self: *Package, gpa: std.mem.Allocator) Error![]u8 {
        var out = std.ArrayList(u8).init(gpa);
        errdefer out.deinit();
        var cd = std.ArrayList(u8).init(gpa);
        defer cd.deinit();
        var count: u16 = 0;
        for (self.parts.items) |*part| {
            if (part.removed) continue;
            var method = part.method;
            var crc = part.crc;
            var size = part.size;
            var body = part.raw;
            var packed_buf: ?[]u8 = null;
            defer if (packed_buf) |b| gpa.free(b);
            if (part.data) |d| {
                crc = std.hash.Crc32.hash(d);
                size = std.math.cast(u32, d.len) orelse return error.Unsupported;
                if (d.len < 64) {
                    method = 0;
                    body = d;
                } else {
                    method = 8;
                    packed_buf = try deflate(gpa, d);
                    body = packed_buf.?;
                }
            }
            // No data descriptor, the sizes are known here:
            var flags = part.flags & ~@as(u16, 0x0008);
            if (part.data != null) flags &= 0x0800;
            if (!std.unicode.utf8ValidateSlice(part.name)) flags &= ~@as(u16, 0x0800);
            const offset = std.math.cast(u32, out.items.len) orelse return error.Unsupported;
            const csize = std.math.cast(u32, body.len) orelse return error.Unsupported;
            const name_len: u16 = @intCast(part.name.len);
            const w = out.writer();
            try w.writeInt(u32, 0x04034b50, .little);
            try w.writeInt(u16, 20, .little);
            try w.writeInt(u16, flags, .little);
            try w.writeInt(u16, method, .little);
            try w.writeInt(u16, part.time, .little);
            try w.writeInt(u16, part.date, .little);
            try w.writeInt(u32, crc, .little);
            try w.writeInt(u32, csize, .little);
            try w.writeInt(u32, size, .little);
            try w.writeInt(u16, name_len, .little);
            try w.writeInt(u16, 0, .little);
            try out.appendSlice(part.name);
            try out.appendSlice(body);

            const c = cd.writer();
            try c.writeInt(u32, 0x02014b50, .little);
            try c.writeInt(u16, part.made_by, .little);
            try c.writeInt(u16, 20, .little);
            try c.writeInt(u16, flags, .little);
            try c.writeInt(u16, method, .little);
            try c.writeInt(u16, part.time, .little);
            try c.writeInt(u16, part.date, .little);
            try c.writeInt(u32, crc, .little);
            try c.writeInt(u32, csize, .little);
            try c.writeInt(u32, size, .little);
            try c.writeInt(u16, name_len, .little);
            try c.writeInt(u16, 0, .little); // extra
            try c.writeInt(u16, 0, .little); // comment
            try c.writeInt(u16, 0, .little); // disk
            try c.writeInt(u16, 0, .little); // internal attributes
            try c.writeInt(u32, part.ext_attr, .little);
            try c.writeInt(u32, offset, .little);
            try cd.appendSlice(part.name);
            count += 1;
        }
        const cd_at = std.math.cast(u32, out.items.len) orelse return error.Unsupported;
        try out.appendSlice(cd.items);
        const w = out.writer();
        try w.writeInt(u32, 0x06054b50, .little);
        try w.writeInt(u16, 0, .little);
        try w.writeInt(u16, 0, .little);
        try w.writeInt(u16, count, .little);
        try w.writeInt(u16, count, .little);
        try w.writeInt(u32, @intCast(cd.items.len), .little);
        try w.writeInt(u32, cd_at, .little);
        try w.writeInt(u16, 0, .little);
        return out.toOwnedSlice();
    }
};

// DEFLATE: the std codecs, their state on the heap (the compressor
// is about 395 KiB, the decompressor 74 KiB)

fn inflate(a: std.mem.Allocator, raw: []const u8, size: u32) Error![]u8 {
    var fbs = std.io.fixedBufferStream(raw);
    const R = @TypeOf(fbs.reader());
    const D = std.compress.flate.Decompressor(R);
    const d = try a.create(D);
    defer a.destroy(d);
    d.* = .{ .bits = @FieldType(D, "bits").init(fbs.reader()) };
    const out = try a.alloc(u8, size);
    const n = d.reader().readAll(out) catch return error.BadZip;
    if (n != size) return error.BadZip;
    return out;
}

fn deflate(gpa: std.mem.Allocator, data: []const u8) Error![]u8 {
    var out = std.ArrayList(u8).init(gpa);
    errdefer out.deinit();
    const W = @TypeOf(out.writer());
    const C = std.compress.flate.Compressor(W);
    const c = try gpa.create(C);
    defer gpa.destroy(c);
    c.* = .{
        .wrt = out.writer(),
        .block_writer = @FieldType(C, "block_writer").init(out.writer()),
        .level = @FieldType(C, "level").get(.default),
    };
    c.writer().writeAll(data) catch return error.OutOfMemory;
    c.finish() catch return error.OutOfMemory;
    return out.toOwnedSlice();
}

// RELATIONSHIPS AND CONTENT TYPES

pub const Rel = struct {
    id: []const u8,
    type: []const u8,
    target: []const u8,
    external: bool,
};

// "word/document.xml" -> "word/_rels/document.xml.rels"
pub fn relsName(buf: []u8, part: []const u8) []const u8 {
    const slash = std.mem.lastIndexOfScalar(u8, part, '/');
    const dir = if (slash) |s| part[0 .. s + 1] else "";
    const base = if (slash) |s| part[s + 1 ..] else part;
    return std.fmt.bufPrint(buf, "{s}_rels/{s}.rels", .{ dir, base }) catch "";
}

// A target relative to the part's folder, as a part name:
pub fn resolve(buf: []u8, from_part: []const u8, target: []const u8) []const u8 {
    var fba = std.heap.FixedBufferAllocator.init(buf);
    var segs = std.ArrayList([]const u8).init(fba.allocator());
    var path = std.ArrayList(u8).init(fba.allocator());
    var t = target;
    if (t.len > 0 and t[0] == '/') {
        t = t[1..];
    } else if (std.mem.lastIndexOfScalar(u8, from_part, '/')) |s| {
        var it = std.mem.splitScalar(u8, from_part[0..s], '/');
        while (it.next()) |seg| segs.append(seg) catch return target;
    }
    var it = std.mem.splitScalar(u8, t, '/');
    while (it.next()) |seg| {
        if (seg.len == 0 or std.mem.eql(u8, seg, ".")) continue;
        if (std.mem.eql(u8, seg, "..")) {
            _ = segs.pop();
        } else segs.append(seg) catch return target;
    }
    for (segs.items, 0..) |seg, i| {
        if (i > 0) path.append('/') catch return target;
        path.appendSlice(seg) catch return target;
    }
    return path.items;
}

// The relationships of a .rels part's XML (values decoded):
pub fn parseRels(a: std.mem.Allocator, text: []const u8) ![]Rel {
    var list = std.ArrayList(Rel).init(a);
    var r = xml.Reader.init(text);
    while (true) {
        const t = r.next() catch break;
        if (t.kind == .eof) break;
        if (t.kind != .start or !std.mem.eql(u8, xml.localName(t.name), "Relationship")) continue;
        const mode = xml.attr(t.attrs, "TargetMode") orelse "";
        try list.append(.{
            .id = try xml.decodeAlloc(a, xml.attr(t.attrs, "Id") orelse ""),
            .type = try xml.decodeAlloc(a, xml.attr(t.attrs, "Type") orelse ""),
            .target = try xml.decodeAlloc(a, xml.attr(t.attrs, "Target") orelse ""),
            .external = std.mem.eql(u8, mode, "External"),
        });
    }
    return list.toOwnedSlice();
}

// The first relationship whose type ends with suffix:
pub fn relOfType(rels: []const Rel, suffix: []const u8) ?Rel {
    for (rels) |rel| {
        if (std.mem.endsWith(u8, rel.type, suffix)) return rel;
    }
    return null;
}

pub fn relById(rels: []const Rel, id: []const u8) ?Rel {
    for (rels) |rel| {
        if (std.mem.eql(u8, rel.id, id)) return rel;
    }
    return null;
}

const rels_ns = "http://schemas.openxmlformats.org/package/2006/relationships";

// A relationship added to the part's .rels (made if missing);
// its new id
pub fn addRel(pkg: *Package, part: []const u8, rel_type: []const u8, target: []const u8) ![]const u8 {
    const a = pkg.allocator();
    var nb: [512]u8 = undefined;
    const rn = relsName(&nb, part);
    const old = (try pkg.read(rn)) orelse
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<Relationships xmlns=\"" ++ rels_ns ++ "\"></Relationships>";
    const rels = try parseRels(a, old);
    var n: usize = rels.len + 1;
    var id: []const u8 = undefined;
    while (true) : (n += 1) {
        id = try std.fmt.allocPrint(a, "rId{d}", .{n});
        if (relById(rels, id) == null) break;
    }
    var out = std.ArrayList(u8).init(a);
    const close = std.mem.lastIndexOf(u8, old, "</Relationships>") orelse return error.BadZip;
    try out.appendSlice(old[0..close]);
    try out.appendSlice("<Relationship Id=\"");
    try out.appendSlice(id);
    try out.appendSlice("\" Type=\"");
    try xml.escapeAttr(&out, rel_type);
    try out.appendSlice("\" Target=\"");
    try xml.escapeAttr(&out, target);
    try out.appendSlice("\"/>");
    try out.appendSlice(old[close..]);
    try pkg.put(rn, out.items);
    return id;
}

// Relationships of the part whose target is target, taken out:
pub fn removeRel(pkg: *Package, part: []const u8, target: []const u8) !void {
    const a = pkg.allocator();
    var nb: [512]u8 = undefined;
    const rn = relsName(&nb, part);
    const old = (try pkg.read(rn)) orelse return;
    var out = std.ArrayList(u8).init(a);
    var r = xml.Reader.init(old);
    var last: usize = 0;
    var changed = false;
    while (true) {
        const t = r.next() catch return;
        if (t.kind == .eof) break;
        if (t.kind != .start or !std.mem.eql(u8, xml.localName(t.name), "Relationship")) continue;
        const tg = xml.attr(t.attrs, "Target") orelse continue;
        if (!std.mem.eql(u8, tg, target)) continue;
        const e = try r.skip(t);
        try out.appendSlice(old[last..t.start]);
        last = e.end;
        changed = true;
    }
    if (!changed) return;
    try out.appendSlice(old[last..]);
    try pkg.put(rn, out.items);
}

// [Content_Types].xml: an Override for the part, unless it is there
pub fn addOverride(pkg: *Package, part: []const u8, content_type: []const u8) !void {
    const a = pkg.allocator();
    const old = (try pkg.read("[Content_Types].xml")) orelse return error.BadZip;
    var pn: [512]u8 = undefined;
    const name = std.fmt.bufPrint(&pn, "/{s}", .{part}) catch return error.BadZip;
    var r = xml.Reader.init(old);
    while (true) {
        const t = r.next() catch break;
        if (t.kind == .eof) break;
        if (t.kind != .start or !std.mem.eql(u8, xml.localName(t.name), "Override")) continue;
        const p = xml.attr(t.attrs, "PartName") orelse continue;
        if (std.ascii.eqlIgnoreCase(p, name)) return;
    }
    const close = std.mem.lastIndexOf(u8, old, "</Types>") orelse return error.BadZip;
    var out = std.ArrayList(u8).init(a);
    try out.appendSlice(old[0..close]);
    try out.appendSlice("<Override PartName=\"");
    try xml.escapeAttr(&out, name);
    try out.appendSlice("\" ContentType=\"");
    try xml.escapeAttr(&out, content_type);
    try out.appendSlice("\"/>");
    try out.appendSlice(old[close..]);
    try pkg.put("[Content_Types].xml", out.items);
}

pub fn removeOverride(pkg: *Package, part: []const u8) !void {
    const a = pkg.allocator();
    const old = (try pkg.read("[Content_Types].xml")) orelse return;
    var pn: [512]u8 = undefined;
    const name = std.fmt.bufPrint(&pn, "/{s}", .{part}) catch return;
    var r = xml.Reader.init(old);
    while (true) {
        const t = r.next() catch return;
        if (t.kind == .eof) return;
        if (t.kind != .start or !std.mem.eql(u8, xml.localName(t.name), "Override")) continue;
        const p = xml.attr(t.attrs, "PartName") orelse continue;
        if (!std.ascii.eqlIgnoreCase(p, name)) continue;
        const e = try r.skip(t);
        var out = std.ArrayList(u8).init(a);
        try out.appendSlice(old[0..t.start]);
        try out.appendSlice(old[e.end..]);
        try pkg.put("[Content_Types].xml", out.items);
        return;
    }
}

// TESTS

test "write, read back, keep raw" {
    const gpa = std.testing.allocator;
    var p = Package.initEmpty(gpa);
    defer p.deinit();
    const big = "hello hello hello hello hello hello hello hello hello hello hello hello hello";
    try p.put("[Content_Types].xml", "<Types></Types>");
    try p.put("word/document.xml", big);
    const bytes = try p.write(gpa);
    defer gpa.free(bytes);

    var q = try Package.open(gpa, bytes);
    defer q.deinit();
    try std.testing.expectEqual(@as(usize, 2), q.parts.items.len);
    try std.testing.expectEqualStrings(big, (try q.read("/word/document.xml")).?);
    try std.testing.expectEqual(@as(u16, 8), q.find("word/document.xml").?.method);
    try addOverride(&q, "word/x.xml", "t/x");
    try addOverride(&q, "word/x.xml", "t/x");
    const ct = (try q.read("[Content_Types].xml")).?;
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, ct, "Override"));
    const raw_before = q.find("word/document.xml").?.raw;
    const again = try q.write(gpa);
    defer gpa.free(again);
    var r = try Package.open(gpa, again);
    defer r.deinit();
    try std.testing.expectEqualSlices(u8, raw_before, r.find("word/document.xml").?.raw);
    try removeOverride(&r, "word/x.xml");
    try std.testing.expectEqualStrings("<Types></Types>", (try r.read("[Content_Types].xml")).?);
}

test "relationships" {
    const gpa = std.testing.allocator;
    var p = Package.initEmpty(gpa);
    defer p.deinit();
    var b: [256]u8 = undefined;
    try std.testing.expectEqualStrings("word/_rels/document.xml.rels", relsName(&b, "word/document.xml"));
    try std.testing.expectEqualStrings("_rels/.rels", relsName(&b, ""));
    try std.testing.expectEqualStrings("word/media/a.png", resolve(&b, "word/document.xml", "media/a.png"));
    try std.testing.expectEqualStrings("xl/sheet.xml", resolve(&b, "xl/worksheets/s.xml", "../sheet.xml"));
    try std.testing.expectEqualStrings("xl/x.xml", resolve(&b, "xl/workbook.xml", "/xl/x.xml"));
    const id = try addRel(&p, "word/document.xml", "http://x/numbering", "numbering.xml");
    try std.testing.expectEqualStrings("rId1", id);
    const id2 = try addRel(&p, "word/document.xml", "http://x/styles", "styles.xml");
    try std.testing.expectEqualStrings("rId2", id2);
    const rels = try parseRels(p.allocator(), (try p.read("word/_rels/document.xml.rels")).?);
    try std.testing.expectEqualStrings("styles.xml", relOfType(rels, "/styles").?.target);
    try removeRel(&p, "word/document.xml", "numbering.xml");
    const rels2 = try parseRels(p.allocator(), (try p.read("word/_rels/document.xml.rels")).?);
    try std.testing.expectEqual(@as(usize, 1), rels2.len);
}
