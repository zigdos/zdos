// INI FILES (GetPrivateProfileString ...): read and written whole.
// A bare file name is in the Windows folder (GetWindowsDirectory,
// \SYSTEM), as on Windows; WIN.INI is the profile.
// Names compare without case, values lose their spaces and one
// pair of quotes. A: UTF-8, as KERNEL's others.
// A file the user may not write (in the Windows folder, \PROGRAMS ...)
// goes to Windows' virtual store.
const std = @import("std");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const program = @import("program.zig");
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const UINT = u32;
const CA = ?[*:0]const u8;
const CW = ?[*:0]const u16;

const max_file = 1 << 20;

// The file's path: a bare name in the Windows folder
fn pathOf(name: []const u8, buf: []u8) ?[]const u8 {
    if (std.mem.indexOfAny(u8, name, "\\/:") != null) {
        if (name.len >= buf.len) return null;
        @memcpy(buf[0..name.len], name);
        for (buf[0..name.len]) |*c| if (c.* == '/') {
            c.* = '\\';
        };
        return buf[0..name.len];
    }
    var db: [64]u8 = undefined;
    const d = db[0..program.GetWindowsDirectoryA(&db, db.len)];
    return std.fmt.bufPrint(buf, "{s}\\{s}", .{ d, name }) catch null;
}

// VIRTUAL STORE: as Windows does for programs that aren't elevated,
// a file on the system drive the user may not write is written to
// %LOCALAPPDATA%\VirtualStore\<its path> instead, and read from
// there once that copy exists

fn storeOf(path: []const u8, buf: []u8) ?[]const u8 {
    var db: [8]u8 = undefined;
    const dn = program.GetEnvironmentVariableA("SystemDrive", &db, db.len);
    const drive: []const u8 = if (dn == 2) db[0..2] else "C:";
    if (path.len < 4 or !std.ascii.eqlIgnoreCase(path[0..2], drive) or path[2] != '\\') return null;
    var lb: [kern.max_path]u8 = undefined;
    const ln = program.GetEnvironmentVariableA("LOCALAPPDATA", &lb, lb.len);
    if (ln == 0 or ln >= lb.len) return null;
    const local = lb[0..ln];
    // the user's own files stay where they are:
    if (std.ascii.startsWithIgnoreCase(path, local)) return null;
    return std.fmt.bufPrint(buf, "{s}\\VirtualStore\\{s}", .{ local, path[3..] }) catch null;
}

// Where the file is read: its store copy, if there is one
fn readPath(path: []const u8, buf: []u8) []const u8 {
    const store = storeOf(path, buf) orelse return path;
    _ = zdos.stat(store) catch return path;
    return store;
}

// The store copy's folders, made as needed
fn makeFolders(path: []const u8) void {
    var i: usize = 3;
    while (std.mem.indexOfScalarPos(u8, path, i, '\\')) |k| : (i = k + 1) {
        zdos.makeDir(path[0..k]) catch {};
    }
}

// The file's text (empty if missing), the caller's to free
fn load(path: []const u8) []u8 {
    const f = zdos.open(path, .read) catch return &.{};
    defer f.close();
    var list: std.ArrayListUnmanaged(u8) = .empty;
    var buf: [4096]u8 = undefined;
    while (list.items.len < max_file) {
        const n = f.read(&buf) catch break;
        if (n == 0) break;
        list.appendSlice(a, buf[0..n]) catch break;
    }
    return list.toOwnedSlice(a) catch &.{};
}

fn sectionOf(line: []const u8) ?[]const u8 {
    const l = std.mem.trim(u8, line, " \t");
    if (l.len < 2 or l[0] != '[') return null;
    const end = std.mem.indexOfScalar(u8, l, ']') orelse return null;
    return std.mem.trim(u8, l[1..end], " \t");
}

fn keyOf(line: []const u8) ?[]const u8 {
    const l = std.mem.trim(u8, line, " \t");
    if (l.len == 0 or l[0] == ';') return null;
    const eq = std.mem.indexOfScalar(u8, l, '=') orelse return null;
    return std.mem.trim(u8, l[0..eq], " \t");
}

fn valueOf(line: []const u8) []const u8 {
    const eq = std.mem.indexOfScalar(u8, line, '=').?;
    const v = std.mem.trim(u8, line[eq + 1 ..], " \t\r");
    if (v.len >= 2 and (v[0] == '"' or v[0] == '\'') and v[v.len - 1] == v[0]) return v[1 .. v.len - 1];
    return v;
}

// READING: what the call asks for, as UTF-8 into out: a value, or
// a list (each name followed by a 0); null: not there
fn query(text: []const u8, section: ?[]const u8, key: ?[]const u8, out: *std.ArrayListUnmanaged(u8)) bool {
    var in = false;
    var found = false;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimRight(u8, raw, "\r");
        if (sectionOf(line)) |s| {
            const sec = section orelse {
                out.appendSlice(a, s) catch {};
                out.append(a, 0) catch {};
                continue;
            };
            in = std.ascii.eqlIgnoreCase(s, sec);
            if (in) found = true;
            continue;
        }
        if (!in) continue;
        const k = keyOf(line) orelse continue;
        const want = key orelse {
            out.appendSlice(a, k) catch {};
            out.append(a, 0) catch {};
            continue;
        };
        if (!std.ascii.eqlIgnoreCase(k, want)) continue;
        out.appendSlice(a, valueOf(line)) catch {};
        return true;
    }
    return section == null or (key == null and found);
}

// Into the caller's buffer (units of T): a value cut at size - 1,
// a list ended by a second 0 (cut: size - 2, as Windows)
fn emit(comptime T: type, src: []const T, list: bool, out: ?[*]T, size: DWORD) DWORD {
    const o = out orelse return 0;
    if (size == 0) return 0;
    if (!list) {
        const n = @min(src.len, size - 1);
        @memcpy(o[0..n], src[0..n]);
        o[n] = 0;
        return @intCast(n);
    }
    if (src.len + 1 <= size) {
        @memcpy(o[0..src.len], src);
        o[src.len] = 0;
        if (src.len == 0 and size > 1) o[1] = 0;
        return @intCast(src.len);
    }
    if (size < 2) {
        o[0] = 0;
        return 0;
    }
    @memcpy(o[0 .. size - 2], src[0 .. size - 2]);
    o[size - 2] = 0;
    o[size - 1] = 0;
    return size - 2;
}

fn utf16Of(s: []const u8) []u16 {
    var list: std.ArrayListUnmanaged(u16) = .empty;
    var it = std.unicode.Utf8View.initUnchecked(s).iterator();
    while (it.nextCodepoint()) |cp| {
        if (cp >= 0x10000) {
            const v = cp - 0x10000;
            list.append(a, @intCast(0xD800 + (v >> 10))) catch break;
            list.append(a, @intCast(0xDC00 + (v & 0x3FF))) catch break;
        } else list.append(a, @intCast(cp)) catch break;
    }
    return list.toOwnedSlice(a) catch &.{};
}

// The answer as UTF-8 (the caller frees it), and whether a list
fn answer(section: ?[]const u8, key: ?[]const u8, def: ?[]const u8, file: []const u8) struct { []u8, bool } {
    var pb: [kern.max_path]u8 = undefined;
    var out: std.ArrayListUnmanaged(u8) = .empty;
    const list = section == null or key == null;
    var sb: [kern.max_path]u8 = undefined;
    const path = pathOf(file, &pb) orelse return .{ &.{}, list };
    const text = load(readPath(path, &sb));
    defer a.free(text);
    if (!query(text, section, key, &out) and !list) {
        out.clearRetainingCapacity();
        out.appendSlice(a, std.mem.trimRight(u8, def orelse "", " \t")) catch {};
    }
    return .{ out.toOwnedSlice(a) catch &.{}, list };
}

fn spanA(p: CA) ?[]const u8 {
    return if (p) |s| std.mem.span(s) else null;
}

// A W argument as UTF-8 in buf
fn spanW(p: CW, buf: []u8) ?[]const u8 {
    return if (p) |s| zdos.win32.fromWide(s, -1, buf) else null;
}

pub fn GetPrivateProfileStringA(section: CA, key: CA, def: CA, out: ?[*]u8, size: DWORD, file: CA) callconv(cc) DWORD {
    const r = answer(spanA(section), spanA(key), spanA(def), spanA(file) orelse "WIN.INI");
    defer a.free(r[0]);
    return emit(u8, r[0], r[1], out, size);
}

pub fn GetPrivateProfileStringW(section: CW, key: CW, def: CW, out: ?[*]u16, size: DWORD, file: CW) callconv(cc) DWORD {
    var sb: [256]u8 = undefined;
    var kb: [256]u8 = undefined;
    var db: [1024]u8 = undefined;
    var fb: [kern.max_path]u8 = undefined;
    const r = answer(spanW(section, &sb), spanW(key, &kb), spanW(def, &db), spanW(file, &fb) orelse "WIN.INI");
    defer a.free(r[0]);
    const w = utf16Of(r[0]);
    defer a.free(w);
    return emit(u16, w, r[1], out, size);
}

pub fn GetProfileStringA(section: CA, key: CA, def: CA, out: ?[*]u8, size: DWORD) callconv(cc) DWORD {
    return GetPrivateProfileStringA(section, key, def, out, size, "WIN.INI");
}

pub fn GetProfileStringW(section: CW, key: CW, def: CW, out: ?[*]u16, size: DWORD) callconv(cc) DWORD {
    const win_ini = std.unicode.utf8ToUtf16LeStringLiteral("WIN.INI");
    return GetPrivateProfileStringW(section, key, def, out, size, win_ini);
}

pub fn GetPrivateProfileIntA(section: CA, key: CA, def: i32, file: CA) callconv(cc) UINT {
    var buf: [32]u8 = undefined;
    const n = GetPrivateProfileStringA(section orelse return @bitCast(def), key orelse return @bitCast(def), "", &buf, buf.len, file);
    return @bitCast(intOf(buf[0..n]) orelse def);
}

pub fn GetPrivateProfileIntW(section: CW, key: CW, def: i32, file: CW) callconv(cc) UINT {
    var sb: [256]u8 = undefined;
    var kb: [256]u8 = undefined;
    var fb: [kern.max_path]u8 = undefined;
    const r = answer(spanW(section orelse return @bitCast(def), &sb), spanW(key orelse return @bitCast(def), &kb), "", spanW(file, &fb) orelse "WIN.INI");
    defer a.free(r[0]);
    return @bitCast(intOf(r[0]) orelse def);
}

// Windows' reading: leading digits (0x for hex), else def
fn intOf(s: []const u8) ?i32 {
    const t = std.mem.trim(u8, s, " \t");
    var end: usize = 0;
    if (end < t.len and (t[end] == '-' or t[end] == '+')) end += 1;
    const hex = t.len > end + 1 and t[end] == '0' and (t[end + 1] == 'x' or t[end + 1] == 'X');
    if (hex) end += 2;
    const start = end;
    while (end < t.len and (if (hex) std.ascii.isHex(t[end]) else std.ascii.isDigit(t[end]))) end += 1;
    if (end == start) return null;
    if (hex) {
        const v = std.fmt.parseInt(u32, t[start..end], 16) catch return null;
        const i: i32 = @bitCast(v);
        return if (t[0] == '-') -%i else i;
    }
    return std.fmt.parseInt(i32, t[0..end], 10) catch null;
}

// A section's "key=value" lines, each followed by a 0
fn sectionText(section: []const u8, file: []const u8) []u8 {
    var pb: [kern.max_path]u8 = undefined;
    var out: std.ArrayListUnmanaged(u8) = .empty;
    var sb: [kern.max_path]u8 = undefined;
    const path = pathOf(file, &pb) orelse return &.{};
    const text = load(readPath(path, &sb));
    defer a.free(text);
    var in = false;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (sectionOf(line)) |s| {
            in = std.ascii.eqlIgnoreCase(s, section);
            continue;
        }
        if (!in or line.len == 0 or line[0] == ';') continue;
        out.appendSlice(a, line) catch {};
        out.append(a, 0) catch {};
    }
    return out.toOwnedSlice(a) catch &.{};
}

pub fn GetProfileSectionA(section: CA, out: ?[*]u8, size: DWORD) callconv(cc) DWORD {
    const t = sectionText(spanA(section) orelse "", "WIN.INI");
    defer a.free(t);
    return emit(u8, t, true, out, size);
}

pub fn GetProfileSectionW(section: CW, out: ?[*]u16, size: DWORD) callconv(cc) DWORD {
    var sb: [256]u8 = undefined;
    const t = sectionText(spanW(section, &sb) orelse "", "WIN.INI");
    defer a.free(t);
    const w = utf16Of(t);
    defer a.free(w);
    return emit(u16, w, true, out, size);
}

// WRITING: the file again, with the key changed, added or deleted
// (value null), or the section deleted (key null)
fn write(section_in: ?[]const u8, key: ?[]const u8, value: ?[]const u8, file: []const u8) BOOL {
    // all null: Windows flushes its cache; there is none:
    const section = section_in orelse return @intFromBool(key == null and value == null);
    var pb: [kern.max_path]u8 = undefined;
    var sb: [kern.max_path]u8 = undefined;
    const path = pathOf(file, &pb) orelse return kern.failWith(E.INVALID_PARAMETER);
    const from = readPath(path, &sb);
    const text = load(from);
    defer a.free(text);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(a);
    var in = false;
    var seen = false;
    var done = false;
    // where the section's last key line ends in out (an insert there):
    var insert_at: ?usize = null;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        if (raw.len == 0 and lines.peek() == null) break;
        const line = std.mem.trimRight(u8, raw, "\r");
        if (sectionOf(line)) |s| {
            if (in and !done and insert_at == null) insert_at = out.items.len;
            in = std.ascii.eqlIgnoreCase(s, section);
            if (in) {
                seen = true;
                insert_at = null;
                if (key == null) continue;
            }
        } else if (in) {
            if (key == null) continue;
            if (keyOf(line)) |k| if (std.ascii.eqlIgnoreCase(k, key.?)) {
                if (value) |v| {
                    out.writer(a).print("{s}={s}\r\n", .{ k, v }) catch return 0;
                }
                done = true;
                continue;
            };
            if (std.mem.trim(u8, line, " \t").len > 0) {
                out.appendSlice(a, line) catch return 0;
                out.appendSlice(a, "\r\n") catch return 0;
                insert_at = out.items.len;
                continue;
            }
        }
        out.appendSlice(a, line) catch return 0;
        out.appendSlice(a, "\r\n") catch return 0;
    }
    if (key != null and value != null and !done) {
        var add: std.ArrayListUnmanaged(u8) = .empty;
        defer add.deinit(a);
        if (!seen) add.writer(a).print("[{s}]\r\n", .{section}) catch return 0;
        add.writer(a).print("{s}={s}\r\n", .{ key.?, value.? }) catch return 0;
        const at = if (seen) (insert_at orelse out.items.len) else out.items.len;
        out.insertSlice(a, at, add.items) catch return 0;
    }
    return save(path, from, out.items);
}

// The new text where it was read (the store copy once there, else
// the file), or the store when the file refuses it
fn save(path: []const u8, from: []const u8, data: []const u8) BOOL {
    const f = zdos.open(from, .write) catch |err| blk: {
        if (err != error.AccessDenied or from.ptr != path.ptr) return kern.fail();
        var tb: [kern.max_path]u8 = undefined;
        const store = storeOf(path, &tb) orelse return kern.fail();
        makeFolders(store);
        break :blk zdos.open(store, .write) catch return kern.fail();
    };
    defer f.close();
    _ = f.write(data) catch return kern.fail();
    return 1;
}

pub fn WritePrivateProfileStringA(section: CA, key: CA, value: CA, file: CA) callconv(cc) BOOL {
    return write(spanA(section), spanA(key), spanA(value), spanA(file) orelse "WIN.INI");
}

pub fn WritePrivateProfileStringW(section: CW, key: CW, value: CW, file: CW) callconv(cc) BOOL {
    var sb: [256]u8 = undefined;
    var kb: [256]u8 = undefined;
    var vb: [4096]u8 = undefined;
    var fb: [kern.max_path]u8 = undefined;
    return write(spanW(section, &sb), spanW(key, &kb), spanW(value, &vb), spanW(file, &fb) orelse "WIN.INI");
}

// SECTIONS, SECTION NAMES, WIN.INI'S WRITES

pub fn GetPrivateProfileSectionA(section: CA, out: ?[*]u8, size: DWORD, file: CA) callconv(cc) DWORD {
    const t = sectionText(spanA(section) orelse "", spanA(file) orelse "WIN.INI");
    defer a.free(t);
    return emit(u8, t, true, out, size);
}

pub fn GetPrivateProfileSectionW(section: CW, out: ?[*]u16, size: DWORD, file: CW) callconv(cc) DWORD {
    var sb: [256]u8 = undefined;
    var fb: [kern.max_path]u8 = undefined;
    const t = sectionText(spanW(section, &sb) orelse "", spanW(file, &fb) orelse "WIN.INI");
    defer a.free(t);
    const w = utf16Of(t);
    defer a.free(w);
    return emit(u16, w, true, out, size);
}

pub fn GetPrivateProfileSectionNamesA(out: ?[*]u8, size: DWORD, file: CA) callconv(cc) DWORD {
    const r = answer(null, null, null, spanA(file) orelse "WIN.INI");
    defer a.free(r[0]);
    return emit(u8, r[0], true, out, size);
}

pub fn GetPrivateProfileSectionNamesW(out: ?[*]u16, size: DWORD, file: CW) callconv(cc) DWORD {
    var fb: [kern.max_path]u8 = undefined;
    const r = answer(null, null, null, spanW(file, &fb) orelse "WIN.INI");
    defer a.free(r[0]);
    const w = utf16Of(r[0]);
    defer a.free(w);
    return emit(u16, w, true, out, size);
}

// A section's lines replaced by lines ("key=value" each with its 0,
// a second 0 at the end); null: the section deleted
fn writeSection(section: []const u8, lines: ?[]const u8, file: []const u8) BOOL {
    var pb: [kern.max_path]u8 = undefined;
    var sb: [kern.max_path]u8 = undefined;
    const path = pathOf(file, &pb) orelse return kern.failWith(E.INVALID_PARAMETER);
    const from = readPath(path, &sb);
    const text = load(from);
    defer a.free(text);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(a);
    var in = false;
    var seen = false;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |raw| {
        if (raw.len == 0 and it.peek() == null) break;
        const line = std.mem.trimRight(u8, raw, "\r");
        if (sectionOf(line)) |s| {
            in = std.ascii.eqlIgnoreCase(s, section);
            if (in) {
                seen = true;
                if (lines) |l| putSection(&out, section, l) catch return 0;
                continue;
            }
        } else if (in) continue;
        out.appendSlice(a, line) catch return 0;
        out.appendSlice(a, "\r\n") catch return 0;
    }
    if (!seen) if (lines) |l| putSection(&out, section, l) catch return 0;
    return save(path, from, out.items);
}

fn putSection(out: *std.ArrayListUnmanaged(u8), section: []const u8, lines: []const u8) !void {
    try out.writer(a).print("[{s}]\r\n", .{section});
    var it = std.mem.splitScalar(u8, lines, 0);
    while (it.next()) |l| {
        if (l.len == 0) continue;
        try out.appendSlice(a, l);
        try out.appendSlice(a, "\r\n");
    }
}

// A double-0-ended list's bytes (its last 0 left out)
fn listA(p: CA) ?[]const u8 {
    const s = p orelse return null;
    var n: usize = 0;
    while (s[n] != 0 or s[n + 1] != 0) n += 1;
    return s[0 .. n + 1];
}

pub fn WritePrivateProfileSectionA(section: CA, lines: CA, file: CA) callconv(cc) BOOL {
    const sec = spanA(section) orelse return kern.failWith(E.INVALID_PARAMETER);
    return writeSection(sec, listA(lines), spanA(file) orelse "WIN.INI");
}

pub fn WritePrivateProfileSectionW(section: CW, lines: CW, file: CW) callconv(cc) BOOL {
    var sb: [256]u8 = undefined;
    var fb: [kern.max_path]u8 = undefined;
    const sec = spanW(section, &sb) orelse return kern.failWith(E.INVALID_PARAMETER);
    const f = spanW(file, &fb) orelse "WIN.INI";
    const w = lines orelse return writeSection(sec, null, f);
    var n: usize = 0;
    while (w[n] != 0 or w[n + 1] != 0) n += 1;
    var list: std.ArrayListUnmanaged(u8) = .empty;
    defer list.deinit(a);
    var ub: [4]u8 = undefined;
    var it = std.unicode.Utf16LeIterator.init(w[0 .. n + 1]);
    while (it.nextCodepoint() catch null) |cp| {
        const k = std.unicode.utf8Encode(cp, &ub) catch continue;
        list.appendSlice(a, ub[0..k]) catch return 0;
    }
    return writeSection(sec, list.items, f);
}

pub fn WriteProfileStringA(section: CA, key: CA, value: CA) callconv(cc) BOOL {
    return WritePrivateProfileStringA(section, key, value, "WIN.INI");
}

pub fn WriteProfileStringW(section: CW, key: CW, value: CW) callconv(cc) BOOL {
    return WritePrivateProfileStringW(section, key, value, std.unicode.utf8ToUtf16LeStringLiteral("WIN.INI"));
}

pub fn WriteProfileSectionA(section: CA, lines: CA) callconv(cc) BOOL {
    return WritePrivateProfileSectionA(section, lines, "WIN.INI");
}

pub fn WriteProfileSectionW(section: CW, lines: CW) callconv(cc) BOOL {
    return WritePrivateProfileSectionW(section, lines, std.unicode.utf8ToUtf16LeStringLiteral("WIN.INI"));
}

// STRUCTS: their bytes in hex (capitals), then a checksum byte (the
// bytes' sum, modulo 256), as Windows writes them

fn getStruct(section: []const u8, key: []const u8, out: ?*anyopaque, size: UINT, file: []const u8) BOOL {
    const o: [*]u8 = @ptrCast(out orelse return kern.failWith(E.INVALID_PARAMETER));
    const r = answer(section, key, "", file);
    defer a.free(r[0]);
    const v = r[0];
    if (v.len != (@as(usize, size) + 1) * 2) return kern.failWith(E.INVALID_DATA);
    var sum: u8 = 0;
    var i: usize = 0;
    while (i <= size) : (i += 1) {
        const b = std.fmt.parseInt(u8, v[i * 2 ..][0..2], 16) catch return kern.failWith(E.INVALID_DATA);
        if (i == size) return if (b == sum) 1 else kern.failWith(E.INVALID_DATA);
        sum +%= b;
        o[i] = b;
    }
    return 1;
}

fn putStruct(section: []const u8, key: []const u8, data: ?*const anyopaque, size: UINT, file: []const u8) BOOL {
    const d: [*]const u8 = @ptrCast(data orelse return write(section, key, null, file));
    var text: std.ArrayListUnmanaged(u8) = .empty;
    defer text.deinit(a);
    var sum: u8 = 0;
    for (d[0..size]) |b| {
        text.writer(a).print("{X:0>2}", .{b}) catch return 0;
        sum +%= b;
    }
    text.writer(a).print("{X:0>2}", .{sum}) catch return 0;
    return write(section, key, text.items, file);
}

pub fn GetPrivateProfileStructA(section: CA, key: CA, out: ?*anyopaque, size: UINT, file: CA) callconv(cc) BOOL {
    const sec = spanA(section) orelse return kern.failWith(E.INVALID_PARAMETER);
    const k = spanA(key) orelse return kern.failWith(E.INVALID_PARAMETER);
    return getStruct(sec, k, out, size, spanA(file) orelse "WIN.INI");
}

pub fn GetPrivateProfileStructW(section: CW, key: CW, out: ?*anyopaque, size: UINT, file: CW) callconv(cc) BOOL {
    var sb: [256]u8 = undefined;
    var kb: [256]u8 = undefined;
    var fb: [kern.max_path]u8 = undefined;
    const sec = spanW(section, &sb) orelse return kern.failWith(E.INVALID_PARAMETER);
    const k = spanW(key, &kb) orelse return kern.failWith(E.INVALID_PARAMETER);
    return getStruct(sec, k, out, size, spanW(file, &fb) orelse "WIN.INI");
}

pub fn WritePrivateProfileStructA(section: CA, key: CA, data: ?*const anyopaque, size: UINT, file: CA) callconv(cc) BOOL {
    const sec = spanA(section) orelse return kern.failWith(E.INVALID_PARAMETER);
    const k = spanA(key) orelse return kern.failWith(E.INVALID_PARAMETER);
    return putStruct(sec, k, data, size, spanA(file) orelse "WIN.INI");
}

pub fn WritePrivateProfileStructW(section: CW, key: CW, data: ?*const anyopaque, size: UINT, file: CW) callconv(cc) BOOL {
    var sb: [256]u8 = undefined;
    var kb: [256]u8 = undefined;
    var fb: [kern.max_path]u8 = undefined;
    const sec = spanW(section, &sb) orelse return kern.failWith(E.INVALID_PARAMETER);
    const k = spanW(key, &kb) orelse return kern.failWith(E.INVALID_PARAMETER);
    return putStruct(sec, k, data, size, spanW(file, &fb) orelse "WIN.INI");
}
