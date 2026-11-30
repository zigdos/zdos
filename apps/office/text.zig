// UTF-8 helpers
const std = @import("std");

// A byte that does not start valid UTF-8 is one character, U+FFFD
pub const Glyph = struct { cp: u21, len: usize };

pub fn glyphAt(bytes: []const u8, i: usize) Glyph {
    const bad: Glyph = .{ .cp = 0xFFFD, .len = 1 };
    if (i >= bytes.len) return bad;
    const b = bytes[i];
    if (b < 0x80) return .{ .cp = b, .len = 1 };
    const n: usize = std.unicode.utf8ByteSequenceLength(b) catch return bad;
    if (i + n > bytes.len) return bad;
    const cp = std.unicode.utf8Decode(bytes[i..][0..n]) catch return bad;
    return .{ .cp = cp, .len = n };
}

pub fn encode(cp: u21, out: *[4]u8) []const u8 {
    const n = std.unicode.utf8Encode(cp, out) catch {
        out[0] = '?';
        return out[0..1];
    };
    return out[0..n];
}

// Characters in s:
pub fn width(s: []const u8) usize {
    var i: usize = 0;
    var n: usize = 0;
    while (i < s.len) : (n += 1) i += glyphAt(s, i).len;
    return n;
}

// The bytes of the first n characters:
pub fn cut(s: []const u8, n: usize) []const u8 {
    var i: usize = 0;
    var k: usize = 0;
    while (i < s.len and k < n) : (k += 1) i += glyphAt(s, i).len;
    return s[0..i];
}

// The start of the character before at (0 at the start):
pub fn prev(s: []const u8, at: usize) usize {
    var i = @min(at, s.len);
    if (i == 0) return 0;
    i -= 1;
    while (i > 0 and s[i] & 0xC0 == 0x80) i -= 1;
    return i;
}

// Case-insensitive search (ASCII letters):
pub fn indexOfIgnoreCase(hay: []const u8, needle: []const u8) ?usize {
    if (needle.len == 0) return 0;
    if (needle.len > hay.len) return null;
    var i: usize = 0;
    while (i + needle.len <= hay.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(hay[i..][0..needle.len], needle)) return i;
    }
    return null;
}

test "glyphs" {
    try std.testing.expectEqual(@as(usize, 3), width("a\u{e9}b"));
    try std.testing.expectEqualStrings("a\u{e9}", cut("a\u{e9}b", 2));
    try std.testing.expectEqual(@as(usize, 1), prev("a\u{e9}", 3));
    try std.testing.expectEqual(@as(u21, 0xFFFD), glyphAt("\xff", 0).cp);
    try std.testing.expectEqual(@as(?usize, 2), indexOfIgnoreCase("abCDe", "cd"));
}
