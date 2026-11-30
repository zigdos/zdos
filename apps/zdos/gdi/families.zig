// INSTALLED FONTS: \SYSTEM\TTF's families, from each file's own
// tables (read in part, not whole): the family's name (name: the
// typographic one, 16, else 1), its weight and slant (OS/2:
// usWeightClass, fsSelection), one width or not (post: isFixedPitch).
// A family's faces: its files; the nearest weight of the slant asked
// for is the one drawn. A file's bytes are read when first drawn.
const std = @import("std");
const zdos = @import("../zdos.zig");

pub const Face = struct {
    path: []u8,
    weight: u16,
    italic: bool,
    data: ?[]u8 = null,
};

pub const Family = struct {
    name: []u8,
    mono: bool,
    faces: std.ArrayListUnmanaged(Face) = .empty,
};

pub const Registry = struct {
    families: std.ArrayListUnmanaged(Family) = .empty,
    scanned: bool = false,

    pub fn deinit(self: *Registry, a: std.mem.Allocator) void {
        for (self.families.items) |*f| {
            for (f.faces.items) |*fc| {
                a.free(fc.path);
                if (fc.data) |d| a.free(d);
            }
            f.faces.deinit(a);
            a.free(f.name);
        }
        self.families.deinit(a);
    }

    // \SYSTEM\TTF on the drive, once
    pub fn scan(self: *Registry, a: std.mem.Allocator, drive: u8) void {
        if (self.scanned) return;
        self.scanned = true;
        var db: [32]u8 = undefined;
        const dir = std.fmt.bufPrint(&db, "{c}:\\SYSTEM\\TTF", .{drive}) catch return;
        const d = zdos.openDir(dir) catch return;
        defer d.close();
        var e: zdos.DirEntry = undefined;
        while (d.next(&e) catch false) {
            const n = e.name();
            if (e.is_dir or !(std.ascii.endsWithIgnoreCase(n, ".ttf") or std.ascii.endsWithIgnoreCase(n, ".otf"))) continue;
            var pb: [160]u8 = undefined;
            const path = std.fmt.bufPrint(&pb, "{s}\\{s}", .{ dir, n }) catch continue;
            self.add(a, path) catch continue;
        }
        std.mem.sort(Family, self.families.items, {}, byName);
    }

    fn byName(_: void, x: Family, y: Family) bool {
        return std.ascii.lessThanIgnoreCase(x.name, y.name);
    }

    fn add(self: *Registry, a: std.mem.Allocator, path: []const u8) !void {
        var nb: [64]u8 = undefined;
        const m = try readMeta(path, &nb);
        const fam = for (self.families.items) |*f| {
            if (std.ascii.eqlIgnoreCase(f.name, m.family)) break f;
        } else blk: {
            const name = try a.dupe(u8, m.family);
            errdefer a.free(name);
            try self.families.append(a, .{ .name = name, .mono = m.mono });
            break :blk &self.families.items[self.families.items.len - 1];
        };
        const p = try a.dupe(u8, path);
        errdefer a.free(p);
        try fam.faces.append(a, .{ .path = p, .weight = m.weight, .italic = m.italic });
    }

    // A family by its name (case ignored): its index
    pub fn find(self: *const Registry, name: []const u8) ?usize {
        for (self.families.items, 0..) |f, i| if (std.ascii.eqlIgnoreCase(f.name, name)) return i;
        return null;
    }

    // The face nearest weight, of the slant asked for if there is one
    pub fn face(self: *Registry, family: usize, weight: u16, italic: bool) ?*Face {
        if (family >= self.families.items.len) return null;
        const faces = self.families.items[family].faces.items;
        var best: ?*Face = null;
        var best_cost: u32 = std.math.maxInt(u32);
        for (faces) |*f| {
            const slant: u32 = if (f.italic == italic) 0 else 10000;
            const cost = slant + @as(u32, @intCast(@abs(@as(i32, f.weight) - @as(i32, weight))));
            if (cost < best_cost) {
                best_cost = cost;
                best = f;
            }
        }
        return best;
    }
};

// THE FILE'S TABLES

const Meta = struct { family: []const u8, weight: u16, italic: bool, mono: bool };

fn be16(b: []const u8) u16 {
    return std.mem.readInt(u16, b[0..2], .big);
}

fn be32(b: []const u8) u32 {
    return std.mem.readInt(u32, b[0..4], .big);
}

// Part of the file: len bytes at offset into buf
fn readAt(f: zdos.File, offset: u32, buf: []u8) ![]u8 {
    try f.seek(offset);
    var done: usize = 0;
    while (done < buf.len) {
        const n = try f.read(buf[done..]);
        if (n == 0) break;
        done += n;
    }
    return buf[0..done];
}

fn readMeta(path: []const u8, name_out: []u8) !Meta {
    const f = try zdos.open(path, .read);
    defer f.close();
    var head: [12 + 16 * 40]u8 = undefined;
    const h = try readAt(f, 0, &head);
    if (h.len < 12) return error.NotFont;
    const tables = @min(be16(h[4..]), (h.len - 12) / 16);
    var name_at: ?[2]u32 = null;
    var os2_at: ?[2]u32 = null;
    var post_at: ?[2]u32 = null;
    for (0..tables) |i| {
        const t = h[12 + 16 * i ..][0..16];
        const loc = [2]u32{ be32(t[8..]), be32(t[12..]) };
        if (std.mem.eql(u8, t[0..4], "name")) name_at = loc;
        if (std.mem.eql(u8, t[0..4], "OS/2")) os2_at = loc;
        if (std.mem.eql(u8, t[0..4], "post")) post_at = loc;
    }
    var m: Meta = .{ .family = "", .weight = 400, .italic = false, .mono = false };
    if (os2_at) |o| {
        var b: [64]u8 = undefined;
        const t = try readAt(f, o[0], &b);
        if (t.len >= 64) {
            m.weight = be16(t[4..]);
            const sel = be16(t[62..]);
            m.italic = sel & 1 != 0;
            if (sel & 0x20 != 0 and m.weight < 600) m.weight = 700;
        }
    }
    if (post_at) |o| {
        var b: [16]u8 = undefined;
        const t = try readAt(f, o[0], &b);
        if (t.len >= 16) m.mono = be32(t[12..]) != 0;
    }
    const n = name_at orelse return error.NotFont;
    var nb: [8192]u8 = undefined;
    const t = try readAt(f, n[0], nb[0..@min(nb.len, n[1])]);
    m.family = familyName(t, 16, name_out) orelse familyName(t, 1, name_out) orelse return error.NotFont;
    return m;
}

// A name record's text: Windows' (UTF-16, US English first), else the
// Mac's (ASCII)
fn familyName(t: []const u8, id: u16, out: []u8) ?[]const u8 {
    if (t.len < 6) return null;
    const count = be16(t[2..]);
    const strings = be16(t[4..]);
    var fallback: ?[]const u8 = null;
    var i: usize = 0;
    while (i < count and 6 + 12 * (i + 1) <= t.len) : (i += 1) {
        const r = t[6 + 12 * i ..][0..12];
        if (be16(r[6..]) != id) continue;
        const platform = be16(r[0..]);
        const lang = be16(r[4..]);
        const len = be16(r[8..]);
        const at = @as(usize, strings) + be16(r[10..]);
        if (at + len > t.len) continue;
        const raw = t[at..][0..len];
        if (platform == 3) {
            var k: usize = 0;
            var j: usize = 0;
            while (j + 1 < raw.len and k < out.len) : (j += 2) {
                const c = be16(raw[j..]);
                out[k] = if (c < 0x80) @intCast(c) else '?';
                k += 1;
            }
            if (lang == 0x409) return out[0..k];
            if (fallback == null) fallback = out[0..k];
        } else if (platform == 1 and fallback == null) {
            const k = @min(raw.len, out.len);
            @memcpy(out[0..k], raw[0..k]);
            fallback = out[0..k];
        }
    }
    return fallback;
}
