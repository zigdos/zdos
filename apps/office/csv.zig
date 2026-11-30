// Delimited text
const std = @import("std");

// Of , ; and tab, the one that splits the first lines most evenly:
pub fn detect(data: []const u8) u8 {
    const cands = [_]u8{ ',', ';', '\t' };
    var best: u8 = ',';
    var best_score: i64 = -1;
    for (cands) |d| {
        var counts: [8]usize = .{0} ** 8;
        var lines: usize = 0;
        var in_q = false;
        var n: usize = 0;
        for (data) |c| {
            if (c == '"') in_q = !in_q;
            if (in_q) continue;
            if (c == d) n += 1;
            if (c == '\n') {
                counts[lines] = n;
                n = 0;
                lines += 1;
                if (lines == counts.len) break;
            }
        }
        if (lines < counts.len and n > 0) {
            counts[lines] = n;
            lines += 1;
        }
        if (lines == 0 or counts[0] == 0) continue;
        // Lines with the first line's count:
        var same: i64 = 0;
        for (counts[0..lines]) |k| {
            if (k == counts[0]) same += 1;
        }
        const score = same * 1000 + @as(i64, @intCast(counts[0]));
        if (score > best_score) {
            best_score = score;
            best = d;
        }
    }
    return best;
}

pub const Field = struct {
    // Unquoted; quotes still doubled where quoted is set:
    raw: []const u8,
    quoted: bool,
    // The last of its line:
    eol: bool,
};

pub const Reader = struct {
    data: []const u8,
    delim: u8,
    i: usize = 0,

    pub fn init(data_in: []const u8, delim: u8) Reader {
        var data = data_in;
        if (std.mem.startsWith(u8, data, "\xEF\xBB\xBF")) data = data[3..];
        return .{ .data = data, .delim = delim };
    }

    pub fn next(self: *Reader) ?Field {
        const d = self.data;
        if (self.i > d.len) return null;
        if (self.i == d.len) {
            self.i += 1;
            // A last line without its line break was ended already:
            if (d.len == 0 or d[d.len - 1] == '\n') return null;
            return null;
        }
        var f: Field = .{ .raw = "", .quoted = false, .eol = false };
        var i = self.i;
        if (d[i] == '"') {
            f.quoted = true;
            const start = i + 1;
            i = start;
            while (i < d.len) : (i += 1) {
                if (d[i] == '"') {
                    if (i + 1 < d.len and d[i + 1] == '"') {
                        i += 1;
                    } else break;
                }
            }
            f.raw = d[start..@min(i, d.len)];
            i = @min(i + 1, d.len);
            // Anything up to the delimiter is dropped:
            while (i < d.len and d[i] != self.delim and d[i] != '\n') i += 1;
        } else {
            const start = i;
            while (i < d.len and d[i] != self.delim and d[i] != '\n') i += 1;
            f.raw = std.mem.trimRight(u8, d[start..i], "\r");
        }
        if (i >= d.len) {
            f.eol = true;
            self.i = d.len + 1;
        } else if (d[i] == '\n') {
            f.eol = true;
            self.i = i + 1;
            if (self.i == d.len) self.i = d.len + 1;
        } else {
            self.i = i + 1;
        }
        return f;
    }
};

// A field's text, quotes undoubled:
pub fn unquote(a: std.mem.Allocator, f: Field) ![]const u8 {
    if (!f.quoted or std.mem.indexOf(u8, f.raw, "\"\"") == null) return f.raw;
    return std.mem.replaceOwned(u8, a, f.raw, "\"\"", "\"");
}

pub fn writeField(out: *std.ArrayList(u8), s: []const u8, delim: u8) !void {
    const needs = std.mem.indexOfAny(u8, s, "\"\r\n") != null or std.mem.indexOfScalar(u8, s, delim) != null or
        (s.len > 0 and (s[0] == ' ' or s[s.len - 1] == ' '));
    if (!needs) return out.appendSlice(s);
    try out.append('"');
    for (s) |c| {
        if (c == '"') try out.append('"');
        try out.append(c);
    }
    try out.append('"');
}

test "detect and read" {
    const data = "name;age;note\r\n\"Smith; John\";42;\"said \"\"hi\"\"\"\r\nAnna;31;\"two\r\nlines\"\r\nBob;;plain\r\n";
    try std.testing.expectEqual(@as(u8, ';'), detect(data));
    try std.testing.expectEqual(@as(u8, ','), detect("a,b\n1,2\n"));
    try std.testing.expectEqual(@as(u8, '\t'), detect("a\tb\tc,d\n1\t2\t3,4\n"));
    var r = Reader.init(data, ';');
    var fields: [12][]const u8 = undefined;
    var eols: [12]bool = undefined;
    var n: usize = 0;
    const a = std.testing.allocator;
    var owned = std.ArrayList([]const u8).init(a);
    defer {
        for (owned.items) |s| a.free(s);
        owned.deinit();
    }
    while (r.next()) |f| : (n += 1) {
        const s = try unquote(a, f);
        if (s.ptr != f.raw.ptr) try owned.append(s);
        fields[n] = s;
        eols[n] = f.eol;
    }
    try std.testing.expectEqual(@as(usize, 12), n);
    try std.testing.expectEqualStrings("Smith; John", fields[3]);
    try std.testing.expectEqualStrings("said \"hi\"", fields[5]);
    try std.testing.expect(eols[5]);
    try std.testing.expectEqualStrings("two\r\nlines", fields[8]);
    try std.testing.expectEqualStrings("", fields[10]);
    try std.testing.expectEqualStrings("plain", fields[11]);
    var out = std.ArrayList(u8).init(a);
    defer out.deinit();
    try writeField(&out, "said \"hi\"", ';');
    try writeField(&out, "a;b", ';');
    try writeField(&out, "ok", ';');
    try std.testing.expectEqualStrings("\"said \"\"hi\"\"\"\"a;b\"ok", out.items);
}

test "last line without break" {
    var r = Reader.init("a,b\n1,2", ',');
    var n: usize = 0;
    while (r.next()) |_| n += 1;
    try std.testing.expectEqual(@as(usize, 4), n);
}
