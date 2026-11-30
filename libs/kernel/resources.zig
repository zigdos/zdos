// RESOURCES: a program's .res data (zig rc's, linked in by zdos-rc),
// handed over by its start-up (zdos_kernel_resources); found by type,
// name and language as Windows' FindResource. A HRSRC is an entry's
// record, LoadResource gives the data itself.
const std = @import("std");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;

const Id = union(enum) { num: u16, name: []const u16 };

pub const Entry = struct { kind: Id, name: Id, lang: u16, data: []const u8 };

var lock: kern.Lock = .{};
var entries: std.ArrayListUnmanaged(Entry) = .empty;

// A .res field: 0xFFFF and a number, or a 0-ended UTF-16 name; where it ends
fn readId(d: []const u8, at: usize) ?struct { id: Id, end: usize } {
    if (at + 2 > d.len) return null;
    const first = std.mem.readInt(u16, d[at..][0..2], .little);
    if (first == 0xFFFF) {
        if (at + 4 > d.len) return null;
        return .{ .id = .{ .num = std.mem.readInt(u16, d[at + 2 ..][0..2], .little) }, .end = at + 4 };
    }
    var i = at;
    while (i + 2 <= d.len and std.mem.readInt(u16, d[i..][0..2], .little) != 0) i += 2;
    if (i + 2 > d.len) return null;
    const units: [*]const u16 = @ptrCast(@alignCast(d.ptr + at));
    return .{ .id = .{ .name = units[0 .. (i - at) / 2] }, .end = i + 2 };
}

// The .res file's records, one after another, each 4-byte aligned:
// DataSize, HeaderSize, TYPE, NAME, DataVersion, MemoryFlags,
// LanguageId, Version, Characteristics, then the data
pub fn add(d: []const u8) bool {
    lock.take();
    defer lock.give();
    var at: usize = 0;
    while (at + 8 <= d.len) {
        const size = std.mem.readInt(u32, d[at..][0..4], .little);
        const head = std.mem.readInt(u32, d[at + 4 ..][0..4], .little);
        if (head < 32 or at + head + size > d.len) return false;
        const t = readId(d, at + 8) orelse return false;
        const n = readId(d, t.end) orelse return false;
        const fixed = std.mem.alignForward(usize, n.end, 4);
        const lang = std.mem.readInt(u16, d[fixed + 6 ..][0..2], .little);
        // the empty record that opens every .res: type 0:
        if (!(t.id == .num and t.id.num == 0))
            entries.append(a, .{ .kind = t.id, .name = n.id, .lang = lang, .data = d[at + head ..][0..size] }) catch return false;
        at = std.mem.alignForward(usize, at + head + size, 4);
    }
    return true;
}

// The program's start-up (zdos-rc's object): its resources
pub fn zdos_kernel_resources(p: ?[*]const u8, len: usize) callconv(cc) BOOL {
    return @intFromBool(add((p orelse return 0)[0..len]));
}

// MAKEINTRESOURCE, "#123" and names (case ignored)
fn matches(want: usize, wide: bool, have: Id) bool {
    if (want < 0x10000) return have == .num and have.num == want;
    var buf: [256]u16 = undefined;
    var name: []const u16 = undefined;
    if (wide) {
        const p: [*:0]const u16 = @ptrFromInt(want);
        name = std.mem.span(p);
    } else {
        const p: [*:0]const u8 = @ptrFromInt(want);
        const n = zdos.win32.toWide(std.mem.span(p), &buf);
        name = buf[0..n];
    }
    if (name.len > 1 and name[0] == '#') {
        var v: u32 = 0;
        for (name[1..]) |c| {
            if (c < '0' or c > '9') return false;
            v = v * 10 + (c - '0');
        }
        return have == .num and have.num == v;
    }
    if (have != .name or have.name.len != name.len) return false;
    for (have.name, name) |x, y| if (zdos.win32.upper(x) != zdos.win32.upper(y)) return false;
    return true;
}

// The language asked for; else neutral, else the first of that name
fn find(kind: usize, name: usize, wide: bool, lang: ?u16) ?*Entry {
    lock.take();
    defer lock.give();
    var first: ?*Entry = null;
    var neutral: ?*Entry = null;
    for (entries.items) |*e| {
        if (!matches(kind, wide, e.kind) or !matches(name, wide, e.name)) continue;
        if (lang) |l| if (e.lang == l) return e;
        if (e.lang == 0 and neutral == null) neutral = e;
        if (first == null) first = e;
    }
    return neutral orelse first;
}

fn isProgram(h: HANDLE) bool {
    return h == 0 or h == 1; // NULL or the program's hInstance
}

pub fn FindResourceW(h: HANDLE, name: ?[*:0]const u16, kind: ?[*:0]const u16) callconv(cc) HANDLE {
    // ERROR_RESOURCE_TYPE_NOT_FOUND:
    if (!isProgram(h)) return @intCast(kern.failWith(1813));
    // ERROR_RESOURCE_NAME_NOT_FOUND:
    const e = find(@intFromPtr(kind), @intFromPtr(name), true, null) orelse return @intCast(kern.failWith(1814));
    return @intFromPtr(e);
}

pub fn FindResourceA(h: HANDLE, name: ?[*:0]const u8, kind: ?[*:0]const u8) callconv(cc) HANDLE {
    if (!isProgram(h)) return @intCast(kern.failWith(1813));
    const e = find(@intFromPtr(kind), @intFromPtr(name), false, null) orelse return @intCast(kern.failWith(1814));
    return @intFromPtr(e);
}

pub fn FindResourceExW(h: HANDLE, kind: ?[*:0]const u16, name: ?[*:0]const u16, lang: u16) callconv(cc) HANDLE {
    if (!isProgram(h)) return @intCast(kern.failWith(1813));
    const e = find(@intFromPtr(kind), @intFromPtr(name), true, lang) orelse return @intCast(kern.failWith(1814));
    return @intFromPtr(e);
}

fn entryOf(r: HANDLE) ?*Entry {
    if (r == 0) return null;
    return @ptrFromInt(r);
}

pub fn LoadResource(_: HANDLE, r: HANDLE) callconv(cc) HANDLE {
    const e = entryOf(r) orelse return @intCast(kern.failWith(E.INVALID_HANDLE));
    return @intFromPtr(e.data.ptr);
}

pub fn LockResource(data: HANDLE) callconv(cc) ?*anyopaque {
    return @ptrFromInt(data);
}

pub fn SizeofResource(_: HANDLE, r: HANDLE) callconv(cc) DWORD {
    const e = entryOf(r) orelse return @intCast(kern.failWith(E.INVALID_HANDLE));
    return @intCast(e.data.len);
}

pub fn FreeResource(_: HANDLE) callconv(cc) BOOL {
    return 0; // as Windows: nothing to free
}

pub fn FindResourceExA(h: HANDLE, kind: ?[*:0]const u8, name: ?[*:0]const u8, lang: u16) callconv(cc) HANDLE {
    if (!isProgram(h)) return @intCast(kern.failWith(1813));
    const e = find(@intFromPtr(kind), @intFromPtr(name), false, lang) orelse return @intCast(kern.failWith(1814));
    return @intFromPtr(e);
}

// ENUMERATING: the program's types, or the names of one type, each
// once, to the program's callback (MAKEINTRESOURCE numbers as
// such, names as strings); the callback's FALSE ends it
// (ERROR_RESOURCE_ENUM_USER_STOP)

const TypeProcW = *const fn (HANDLE, usize, isize) callconv(cc) BOOL;
const NameProcW = *const fn (HANDLE, usize, usize, isize) callconv(cc) BOOL;

fn same(x: Id, y: Id) bool {
    return switch (x) {
        .num => |n| y == .num and y.num == n,
        .name => |n| y == .name and std.mem.eql(u16, n, y.name),
    };
}

// An Id as the callback's argument: its number, or its name (wide:
// the 0-ended units in the data; narrow: UTF-8 into buf)
fn arg(id: Id, wide: bool, buf: []u8) usize {
    return switch (id) {
        .num => |n| n,
        .name => |n| if (wide) @intFromPtr(n.ptr) else blk: {
            const t = zdos.win32.fromWide(n.ptr, @intCast(n.len), buf[0 .. buf.len - 1]);
            buf[t.len] = 0;
            break :blk @intFromPtr(buf.ptr);
        },
    };
}

fn enumTypes(h: HANDLE, f: ?*const anyopaque, param: isize, wide: bool) BOOL {
    if (!isProgram(h)) return kern.failWith(1813);
    const cb: TypeProcW = @ptrCast(@alignCast(f orelse return kern.failWith(E.INVALID_PARAMETER)));
    lock.take();
    const all = a.dupe(Entry, entries.items) catch {
        lock.give();
        return kern.failWith(E.NOT_ENOUGH_MEMORY);
    };
    lock.give();
    defer a.free(all);
    if (all.len == 0) return kern.failWith(1813);
    var buf: [256]u8 = undefined;
    for (all, 0..) |e, i| {
        const seen = for (all[0..i]) |x| {
            if (same(x.kind, e.kind)) break true;
        } else false;
        if (!seen and cb(h, arg(e.kind, wide, &buf), param) == 0) return kern.failWith(15106);
    }
    return 1;
}

fn enumNames(h: HANDLE, kind: usize, f: ?*const anyopaque, param: isize, wide: bool) BOOL {
    if (!isProgram(h)) return kern.failWith(1813);
    const cb: NameProcW = @ptrCast(@alignCast(f orelse return kern.failWith(E.INVALID_PARAMETER)));
    lock.take();
    const all = a.dupe(Entry, entries.items) catch {
        lock.give();
        return kern.failWith(E.NOT_ENOUGH_MEMORY);
    };
    lock.give();
    defer a.free(all);
    var any = false;
    var buf: [256]u8 = undefined;
    for (all, 0..) |e, i| {
        if (!matches(kind, wide, e.kind)) continue;
        const seen = for (all[0..i]) |x| {
            if (matches(kind, wide, x.kind) and same(x.name, e.name)) break true;
        } else false;
        if (seen) continue;
        any = true;
        if (cb(h, kind, arg(e.name, wide, &buf), param) == 0) return kern.failWith(15106);
    }
    if (!any) return kern.failWith(1813);
    return 1;
}

pub fn EnumResourceTypesW(h: HANDLE, f: ?*const anyopaque, param: isize) callconv(cc) BOOL {
    return enumTypes(h, f, param, true);
}

pub fn EnumResourceTypesA(h: HANDLE, f: ?*const anyopaque, param: isize) callconv(cc) BOOL {
    return enumTypes(h, f, param, false);
}

pub fn EnumResourceNamesW(h: HANDLE, kind: ?[*:0]const u16, f: ?*const anyopaque, param: isize) callconv(cc) BOOL {
    return enumNames(h, @intFromPtr(kind), f, param, true);
}

pub fn EnumResourceNamesA(h: HANDLE, kind: ?[*:0]const u8, f: ?*const anyopaque, param: isize) callconv(cc) BOOL {
    return enumNames(h, @intFromPtr(kind), f, param, false);
}

// A name's languages, each once
const LangProc = *const fn (HANDLE, usize, usize, u16, isize) callconv(cc) BOOL;

fn enumLangs(h: HANDLE, kind: usize, name: usize, f: ?*const anyopaque, param: isize, wide: bool) BOOL {
    if (!isProgram(h)) return kern.failWith(1813);
    const cb: LangProc = @ptrCast(@alignCast(f orelse return kern.failWith(E.INVALID_PARAMETER)));
    lock.take();
    const all = a.dupe(Entry, entries.items) catch {
        lock.give();
        return kern.failWith(E.NOT_ENOUGH_MEMORY);
    };
    lock.give();
    defer a.free(all);
    var any = false;
    for (all, 0..) |e, i| {
        if (!matches(kind, wide, e.kind) or !matches(name, wide, e.name)) continue;
        const seen = for (all[0..i]) |x| {
            if (matches(kind, wide, x.kind) and matches(name, wide, x.name) and x.lang == e.lang) break true;
        } else false;
        if (seen) continue;
        any = true;
        if (cb(h, kind, name, e.lang, param) == 0) return kern.failWith(15106);
    }
    if (!any) return kern.failWith(1814); // ERROR_RESOURCE_NAME_NOT_FOUND
    return 1;
}

pub fn EnumResourceLanguagesW(h: HANDLE, kind: ?[*:0]const u16, name: ?[*:0]const u16, f: ?*const anyopaque, param: isize) callconv(cc) BOOL {
    return enumLangs(h, @intFromPtr(kind), @intFromPtr(name), f, param, true);
}

pub fn EnumResourceLanguagesA(h: HANDLE, kind: ?[*:0]const u8, name: ?[*:0]const u8, f: ?*const anyopaque, param: isize) callconv(cc) BOOL {
    return enumLangs(h, @intFromPtr(kind), @intFromPtr(name), f, param, false);
}
