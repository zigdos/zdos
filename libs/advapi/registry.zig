// THE REGISTRY'S HIVES: a tree of keys and values per .reg file
// (REGEDIT4 in UTF-8; version 5's UTF-16 read too). The machine's
// is the boot drive's \SYSTEM\REGISTRY.REG, the user's %HOME%\REGISTRY.REG;
// each program keeps its own copy, read again when the file changed.
// A change takes the hive's lock file, reads the file again,
// changes it and writes it whole (a .TMP renamed into place; one
// left over is read when the file is missing), so programs don't
// lose each other's changes.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");

const a = zdos.allocator;

fn F() *const abi.FilesApi {
    return zdos.table().files;
}

pub const REG_NONE: u32 = 0;
pub const REG_SZ: u32 = 1;
pub const REG_EXPAND_SZ: u32 = 2;
pub const REG_BINARY: u32 = 3;
pub const REG_DWORD: u32 = 4;
pub const REG_MULTI_SZ: u32 = 7;
pub const REG_QWORD: u32 = 11;

pub const Value = struct { name: []u8, kind: u32, data: []u8 };

pub const Key = struct {
    name: []u8,
    keys: std.ArrayListUnmanaged(*Key) = .empty,
    values: std.ArrayListUnmanaged(Value) = .empty,
    volatile_: bool = false, // REG_OPTION_VOLATILE: never written out

    pub fn child(k: *Key, name: []const u8) ?*Key {
        for (k.keys.items) |c| if (eql(c.name, name)) return c;
        return null;
    }

    pub fn value(k: *Key, name: []const u8) ?*Value {
        for (k.values.items) |*v| if (eql(v.name, name)) return v;
        return null;
    }
};

// Names: case ignored (ASCII; others as they are)
pub fn eql(x: []const u8, y: []const u8) bool {
    return std.ascii.eqlIgnoreCase(x, y);
}

pub const Hive = struct {
    root_name: []const u8, // HKEY_LOCAL_MACHINE ...
    path_buf: [400]u8 = undefined,
    path_len: usize = 0,
    arena: std.heap.ArenaAllocator = .init(a),
    root: ?*Key = null,
    stamp: Stamp = .{},
    lock: Lock = .{},
    held: ?i32 = null, // the lock file of a batch
    unsaved: bool = false, // by the batch

    pub fn path(h: *const Hive) []const u8 {
        return h.path_buf[0..h.path_len];
    }

    pub fn alloc(h: *Hive) std.mem.Allocator {
        return h.arena.allocator();
    }

    pub fn newKey(h: *Hive, name: []const u8) ?*Key {
        const k = h.alloc().create(Key) catch return null;
        k.* = .{ .name = h.alloc().dupe(u8, name) catch return null };
        return k;
    }

    // The key at sub (names by '\'), made along the way when make
    pub fn find(h: *Hive, sub: []const u8, make: bool) ?*Key {
        var k = h.root orelse return null;
        var it = std.mem.tokenizeScalar(u8, sub, '\\');
        while (it.next()) |part| {
            if (k.child(part)) |c| {
                k = c;
                continue;
            }
            if (!make) return null;
            const c = h.newKey(part) orelse return null;
            k.keys.append(h.alloc(), c) catch return null;
            k = c;
        }
        return k;
    }

    pub fn setValue(h: *Hive, k: *Key, name: []const u8, kind: u32, data: []const u8) bool {
        const d = h.alloc().dupe(u8, data) catch return false;
        if (k.value(name)) |v| {
            v.kind = kind;
            v.data = d;
            return true;
        }
        const n = h.alloc().dupe(u8, name) catch return false;
        k.values.append(h.alloc(), .{ .name = n, .kind = kind, .data = d }) catch return false;
        return true;
    }

    // READING THE FILE

    // Read again if the file changed since (and the first time)
    pub fn refresh(h: *Hive) void {
        const now = stampOf(h.path());
        if (h.root != null and std.meta.eql(now, h.stamp)) return;
        h.load();
    }

    pub fn load(h: *Hive) void {
        _ = h.arena.reset(.retain_capacity);
        h.root = h.newKey(h.root_name);
        h.stamp = stampOf(h.path());
        var text = readFile(h.path());
        if (text == null) {
            // a write cut short: its .TMP:
            var tb: [410]u8 = undefined;
            text = readFile(std.fmt.bufPrint(&tb, "{s}.TMP", .{h.path()}) catch return);
        }
        if (text) |t| {
            defer a.free(t);
            parse(h, t);
        }
        if (eql(h.root_name, "HKEY_LOCAL_MACHINE")) system(h);
    }

    // Windows' folders under CurrentVersion where the file has none,
    // as the variables say (start-up's: C:\PROGRAMS)
    fn system(h: *Hive) void {
        const k = h.find("SOFTWARE\\Microsoft\\Windows\\CurrentVersion", true) orelse return;
        const pairs = [_][2][]const u8{
            .{ "ProgramFilesDir", "ProgramFiles" },
            .{ "ProgramFilesDir (x86)", "ProgramFiles(x86)" },
            .{ "ProgramW6432Dir", "ProgramW6432" },
            .{ "CommonFilesDir", "CommonProgramFiles" },
            .{ "CommonFilesDir (x86)", "CommonProgramFiles(x86)" },
            .{ "CommonW6432Dir", "CommonProgramW6432" },
        };
        for (pairs) |p| {
            if (k.value(p[0]) != null) continue;
            var vb: [300]u8 = undefined;
            const v = zdos.getVar(p[1], &vb) orelse continue;
            var data: std.ArrayListUnmanaged(u8) = .empty;
            defer data.deinit(a);
            appendUtf16(&data, v) catch continue;
            _ = h.setValue(k, p[0], REG_SZ, data.items);
        }
    }

    // WRITING: the hive's lock file held, its file read first

    pub fn begin(h: *Hive) ?i32 {
        if (h.held) |fd| return fd;
        var lb: [410]u8 = undefined;
        const lp = std.fmt.bufPrint(&lb, "{s}.LCK", .{h.path()}) catch return null;
        ensureFolder(h.path());
        const fd = F().open(lp.ptr, lp.len, .update);
        if (fd < 0) return null;
        if (!F().lock(fd, 0, 0, abi.LockFlags.exclusive, -1)) {
            F().close(fd);
            return null;
        }
        h.load();
        return fd;
    }

    // Written whole: .TMP, then renamed into place; false: not written
    pub fn commit(h: *Hive, lock_fd: i32) bool {
        if (h.held != null) {
            h.unsaved = true;
            return true;
        }
        defer {
            _ = F().unlock(lock_fd, 0, 0);
            F().close(lock_fd);
        }
        var out: std.ArrayListUnmanaged(u8) = .empty;
        defer out.deinit(a);
        write(h, &out) catch return false;
        var tb: [410]u8 = undefined;
        const tmp = std.fmt.bufPrint(&tb, "{s}.TMP", .{h.path()}) catch return false;
        const fd = F().open(tmp.ptr, tmp.len, .write);
        if (fd < 0) return false;
        const n = F().write(fd, out.items.ptr, out.items.len);
        const ok = n == @as(i64, @intCast(out.items.len)) and F().commit(fd);
        F().close(fd);
        if (!ok) {
            _ = F().delete_file(tmp.ptr, tmp.len);
            return false;
        }
        const p = h.path();
        _ = F().delete_file(p.ptr, p.len);
        if (!F().move(tmp.ptr, tmp.len, p.ptr, p.len)) return false;
        h.stamp = stampOf(p);
        return true;
    }

    // Many changes written once, at the end; other programs wait
    pub fn batch(h: *Hive, on: bool) bool {
        h.lock.take();
        defer h.lock.give();
        if (on) {
            if (h.held != null) return false;
            h.unsaved = false;
            h.held = h.begin();
            return h.held != null;
        }
        const fd = h.held orelse return false;
        h.held = null;
        if (!h.unsaved) {
            _ = F().unlock(fd, 0, 0);
            F().close(fd);
            return true;
        }
        if (h.commit(fd)) return true;
        h.load();
        return false;
    }
};

const Stamp = struct { size: u64 = 0, time: abi.Time = abi.no_time, there: bool = false };

fn stampOf(p: []const u8) Stamp {
    var st: abi.StatEx = .{ .size = @sizeOf(abi.StatEx) };
    if (!F().stat_ex(p.ptr, p.len, &st)) return .{};
    return .{ .size = st.file_size, .time = st.modified, .there = true };
}

pub fn readFile(p: []const u8) ?[]u8 {
    const fd = F().open(p.ptr, p.len, .read);
    if (fd < 0) return null;
    defer F().close(fd);
    const size = F().size(fd);
    if (size < 0 or size > 64 * 1024 * 1024) return null;
    const buf = a.alloc(u8, @intCast(size)) catch return null;
    var got: usize = 0;
    while (got < buf.len) {
        const n = F().read(fd, buf.ptr + got, buf.len - got);
        if (n <= 0) break;
        got += @intCast(n);
    }
    return buf[0..got];
}

fn ensureFolder(p: []const u8) void {
    const cut = std.mem.lastIndexOfScalar(u8, p, '\\') orelse return;
    if (cut <= 2) return;
    _ = F().make_dir(p.ptr, cut);
}

// In-process: one thread at a time on a hive's tree
pub const Lock = struct {
    state: std.atomic.Value(u32) = .init(0),

    pub fn take(l: *Lock) void {
        if (l.state.cmpxchgStrong(0, 1, .acquire, .monotonic) == null) return;
        while (l.state.swap(2, .acquire) != 0) _ = zdos.table().threads.futex_wait(&l.state.raw, 2, -1, 0xFFFFFFFF);
    }

    pub fn give(l: *Lock) void {
        if (l.state.swap(0, .release) == 2) _ = zdos.table().threads.futex_wake(&l.state.raw, 1, 0xFFFFFFFF);
    }
};

// THE .REG FORMAT

fn utf16ToUtf8(src: []const u8) ?[]u8 {
    const n = src.len / 2;
    const units = a.alloc(u16, n) catch return null;
    defer a.free(units);
    for (units, 0..) |*u, i| u.* = std.mem.readInt(u16, src[i * 2 ..][0..2], .little);
    const out = a.alloc(u8, n * 3) catch return null;
    const s = zdos.win32.fromWide(units.ptr, @intCast(n), out);
    return a.realloc(out, s.len) catch out[0..s.len];
}

// The text as UTF-8 (a UTF-16 file converted, BOMs gone)
fn decode(t: []const u8) ?[]const u8 {
    if (t.len >= 2 and t[0] == 0xFF and t[1] == 0xFE) return utf16ToUtf8(t[2..]);
    if (t.len >= 3 and std.mem.eql(u8, t[0..3], "\xEF\xBB\xBF")) return t[3..];
    return t;
}

pub fn parse(h: *Hive, raw: []const u8) void {
    const t = decode(raw) orelse return;
    defer if (t.ptr != raw.ptr and t.ptr != raw.ptr + 3) a.free(@constCast(t));
    // lines, a '\' at the end joining the next (hex lists):
    var joined: std.ArrayListUnmanaged(u8) = .empty;
    defer joined.deinit(a);
    var key: ?*Key = null;
    var lines = std.mem.splitScalar(u8, t, '\n');
    var first = true;
    while (lines.next()) |line_raw| {
        var line = std.mem.trim(u8, line_raw, " \t\r");
        if (line.len > 0 and line[line.len - 1] == '\\' and !endsInString(line)) {
            joined.appendSlice(a, line[0 .. line.len - 1]) catch return;
            continue;
        }
        if (joined.items.len > 0) {
            joined.appendSlice(a, line) catch return;
            line = joined.items;
        }
        defer joined.clearRetainingCapacity();
        if (line.len == 0 or line[0] == ';') continue;
        if (first) {
            first = false;
            if (std.mem.eql(u8, line, "REGEDIT4") or std.mem.startsWith(u8, line, "Windows Registry Editor")) continue;
        }
        if (line[0] == '[') {
            const end = std.mem.lastIndexOfScalar(u8, line, ']') orelse continue;
            var p = line[1..end];
            const remove = p.len > 0 and p[0] == '-';
            if (remove) p = p[1..];
            key = null;
            const sub = underRoot(h.root_name, p) orelse continue;
            if (remove) {
                deleteKey(h, sub);
                continue;
            }
            key = h.find(sub, true);
            continue;
        }
        const k = key orelse continue;
        parseValue(h, k, line);
    }
}

// "HKEY_LOCAL_MACHINE\Software\X" (or HKLM\...) as "Software\X";
// null for another hive's
fn underRoot(root: []const u8, p: []const u8) ?[]const u8 {
    // a saved key's root, a whole path:
    if (std.mem.indexOfScalar(u8, root, '\\') != null) {
        if (p.len < root.len or !eql(p[0..root.len], root)) return null;
        if (p.len == root.len) return "";
        return if (p[root.len] == '\\') p[root.len + 1 ..] else null;
    }
    const cut = std.mem.indexOfScalar(u8, p, '\\') orelse p.len;
    const r = p[0..cut];
    const short: []const u8 = if (eql(root, "HKEY_LOCAL_MACHINE")) "HKLM" else if (eql(root, "HKEY_CURRENT_USER")) "HKCU" else "";
    if (!eql(r, root) and !(short.len > 0 and eql(r, short))) return null;
    return if (cut < p.len) p[cut + 1 ..] else "";
}

fn deleteKey(h: *Hive, sub: []const u8) void {
    const cut = std.mem.lastIndexOfScalar(u8, sub, '\\');
    const parent = if (cut) |c| h.find(sub[0..c], false) else h.root;
    const name = if (cut) |c| sub[c + 1 ..] else sub;
    const p = parent orelse return;
    for (p.keys.items, 0..) |c, i| if (eql(c.name, name)) {
        _ = p.keys.orderedRemove(i);
        return;
    };
}

// A line's last '\' inside a quoted string (a value's text), not a join
fn endsInString(line: []const u8) bool {
    var in = false;
    var i: usize = 0;
    while (i < line.len) : (i += 1) {
        if (line[i] == '\\' and in and i + 1 < line.len) {
            i += 1;
            continue;
        }
        if (line[i] == '"') in = !in;
    }
    return in;
}

// "text" with \\ and \" escapes: where it ends (after the quote)
fn unquote(s: []const u8, out: *std.ArrayListUnmanaged(u8)) ?usize {
    if (s.len == 0 or s[0] != '"') return null;
    var i: usize = 1;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '"') return i + 1;
        if (c == '\\' and i + 1 < s.len) {
            i += 1;
            out.append(a, s[i]) catch return null;
            continue;
        }
        out.append(a, c) catch return null;
    }
    return null;
}

fn parseValue(h: *Hive, k: *Key, line: []const u8) void {
    var name: std.ArrayListUnmanaged(u8) = .empty;
    defer name.deinit(a);
    var rest: []const u8 = undefined;
    if (line[0] == '@') {
        rest = std.mem.trimLeft(u8, line[1..], " \t");
    } else {
        const end = unquote(line, &name) orelse return;
        rest = std.mem.trimLeft(u8, line[end..], " \t");
    }
    if (rest.len == 0 or rest[0] != '=') return;
    rest = std.mem.trim(u8, rest[1..], " \t");
    if (std.mem.eql(u8, rest, "-")) {
        for (k.values.items, 0..) |v, i| if (eql(v.name, name.items)) {
            _ = k.values.orderedRemove(i);
            return;
        };
        return;
    }
    var data: std.ArrayListUnmanaged(u8) = .empty;
    defer data.deinit(a);
    var kind: u32 = REG_SZ;
    if (rest[0] == '"') {
        var s: std.ArrayListUnmanaged(u8) = .empty;
        defer s.deinit(a);
        _ = unquote(rest, &s) orelse return;
        appendUtf16(&data, s.items) catch return;
    } else if (std.mem.startsWith(u8, rest, "dword:")) {
        kind = REG_DWORD;
        const v = std.fmt.parseInt(u32, std.mem.trim(u8, rest[6..], " "), 16) catch return;
        data.appendSlice(a, &std.mem.toBytes(std.mem.nativeToLittle(u32, v))) catch return;
    } else if (std.mem.startsWith(u8, rest, "hex")) {
        var r = rest[3..];
        kind = REG_BINARY;
        if (r.len > 0 and r[0] == '(') {
            const close = std.mem.indexOfScalar(u8, r, ')') orelse return;
            kind = std.fmt.parseInt(u32, r[1..close], 16) catch return;
            r = r[close + 1 ..];
        }
        if (r.len == 0 or r[0] != ':') return;
        var bytes = std.mem.tokenizeAny(u8, r[1..], ", \t");
        while (bytes.next()) |b| data.append(a, std.fmt.parseInt(u8, b, 16) catch return) catch return;
    } else return;
    _ = h.setValue(k, name.items, kind, data.items);
}

// A REG_SZ's data: UTF-16LE with its 0
pub fn appendUtf16(out: *std.ArrayListUnmanaged(u8), s: []const u8) !void {
    var it = std.unicode.Utf8View.initUnchecked(s).iterator();
    while (it.nextCodepoint()) |cp| {
        if (cp >= 0x10000) {
            const v = cp - 0x10000;
            try out.appendSlice(a, &std.mem.toBytes(std.mem.nativeToLittle(u16, @intCast(0xD800 + (v >> 10)))));
            try out.appendSlice(a, &std.mem.toBytes(std.mem.nativeToLittle(u16, @intCast(0xDC00 + (v & 0x3FF)))));
        } else try out.appendSlice(a, &std.mem.toBytes(std.mem.nativeToLittle(u16, @intCast(cp))));
    }
    try out.appendSlice(a, &.{ 0, 0 });
}

fn writeQuoted(out: *std.ArrayListUnmanaged(u8), s: []const u8) !void {
    try out.append(a, '"');
    for (s) |c| {
        if (c == '\\' or c == '"') try out.append(a, '\\');
        try out.append(a, c);
    }
    try out.append(a, '"');
}

// A REG_SZ's text if it is one line of whole UTF-16, its 0 at the end
fn plainText(data: []const u8, buf: *std.ArrayListUnmanaged(u8)) bool {
    if (data.len < 2 or data.len % 2 != 0) return false;
    const n = data.len / 2 - 1;
    if (std.mem.readInt(u16, data[n * 2 ..][0..2], .little) != 0) return false;
    for (0..n) |i| {
        const u = std.mem.readInt(u16, data[i * 2 ..][0..2], .little);
        if (u == 0 or u == '\r' or u == '\n') return false;
    }
    const s = utf16ToUtf8(data[0 .. n * 2]) orelse return false;
    defer a.free(s);
    buf.appendSlice(a, s) catch return false;
    return true;
}

fn write(h: *Hive, out: *std.ArrayListUnmanaged(u8)) !void {
    try out.appendSlice(a, "REGEDIT4\r\n");
    var path: std.ArrayListUnmanaged(u8) = .empty;
    defer path.deinit(a);
    try path.appendSlice(a, h.root_name);
    try writeKey(h.root orelse return, &path, out, true);
}

fn writeKey(k: *Key, path: *std.ArrayListUnmanaged(u8), out: *std.ArrayListUnmanaged(u8), is_root: bool) !void {
    if (k.volatile_) return;
    if (!is_root or k.values.items.len > 0) {
        try out.appendSlice(a, "\r\n[");
        try out.appendSlice(a, path.items);
        try out.appendSlice(a, "]\r\n");
    }
    for (k.values.items) |v| {
        if (v.name.len == 0) try out.append(a, '@') else try writeQuoted(out, v.name);
        try out.append(a, '=');
        var text: std.ArrayListUnmanaged(u8) = .empty;
        defer text.deinit(a);
        if (v.kind == REG_SZ and plainText(v.data, &text)) {
            try writeQuoted(out, text.items);
        } else if (v.kind == REG_DWORD and v.data.len == 4) {
            try out.writer(a).print("dword:{x:0>8}", .{std.mem.readInt(u32, v.data[0..4], .little)});
        } else {
            if (v.kind == REG_BINARY) try out.appendSlice(a, "hex:") else try out.writer(a).print("hex({x}):", .{v.kind});
            var col: usize = 8 + v.name.len;
            for (v.data, 0..) |b, i| {
                try out.writer(a).print("{x:0>2}", .{b});
                if (i + 1 < v.data.len) {
                    try out.append(a, ',');
                    col += 3;
                    // as regedit, lines of about 80 columns:
                    if (col > 76) {
                        try out.appendSlice(a, "\\\r\n  ");
                        col = 2;
                    }
                }
            }
        }
        try out.appendSlice(a, "\r\n");
    }
    for (k.keys.items) |c| {
        const at = path.items.len;
        try path.append(a, '\\');
        try path.appendSlice(a, c.name);
        try writeKey(c, path, out, false);
        path.shrinkRetainingCapacity(at);
    }
}

// SAVED KEYS (RegSaveKey's files): one key's tree, its own path
// in the sections

pub fn writeTree(k: *Key, path: []const u8, out: *std.ArrayListUnmanaged(u8)) !void {
    try out.appendSlice(a, "REGEDIT4\r\n");
    var p: std.ArrayListUnmanaged(u8) = .empty;
    defer p.deinit(a);
    try p.appendSlice(a, path);
    try writeKey(k, &p, out, false);
}

// Into h (its arena; root_name unset), the first section's key
// as its root; false: no section
pub fn readTree(h: *Hive, raw: []const u8) bool {
    const t = decode(raw) orelse return false;
    defer if (t.ptr != raw.ptr and t.ptr != raw.ptr + 3) a.free(@constCast(t));
    var lines = std.mem.splitScalar(u8, t, '\n');
    while (lines.next()) |l| {
        const line = std.mem.trim(u8, l, " \t\r");
        if (line.len < 2 or line[0] != '[') continue;
        const end = std.mem.lastIndexOfScalar(u8, line, ']') orelse continue;
        h.root_name = h.alloc().dupe(u8, line[1..end]) catch return false;
        h.root = h.newKey(h.root_name);
        if (h.root == null) return false;
        parse(h, t);
        return true;
    }
    return false;
}
