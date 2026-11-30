// CREDENTIALS: the user's, in the user's registry
// (HKCU\Software\ZDOS\Credentials\Type<n>, a value per target, its
// fields in one binary value), not encrypted: the hive is the
// user's own file. Attributes aren't kept. A credential read is one
// block for CredFree.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../advapi.zig");
const cc = zdos.win32.cc;
const a = zdos.allocator;

const E_NOT_FOUND = 1168;
const E_INVALID_PARAMETER = 87;
const E_INVALID_FLAGS = 1004;
const E_NO_SUCH_LOGON_SESSION = 1312;
const HKCU: usize = 0x80000001;
const REG_BINARY = 3;
const max_blob = 5 * 512; // CRED_MAX_CREDENTIAL_BLOB_SIZE

fn fail(e: u32) i32 {
    core.setLast(e);
    return 0;
}

// CREDENTIALW
const Cred = extern struct {
    Flags: u32,
    Type: u32,
    TargetName: ?[*:0]u16,
    Comment: ?[*:0]u16,
    LastWritten: [2]u32,
    CredentialBlobSize: u32,
    CredentialBlob: ?[*]u8,
    Persist: u32,
    AttributeCount: u32,
    Attributes: ?*anyopaque,
    TargetAlias: ?[*:0]u16,
    UserName: ?[*:0]u16,
};

fn wlen(p: ?[*:0]const u16) usize {
    return if (p) |s| std.mem.len(s) else 0;
}

// The type's key (made when make)
fn typeKey(kind: u32, make: bool) ?usize {
    var nb: [64]u16 = undefined;
    var tb: [64]u8 = undefined;
    const t = std.fmt.bufPrint(&tb, "Software\\ZDOS\\Credentials\\Type{d}", .{kind}) catch return null;
    for (t, 0..) |c, i| nb[i] = c;
    nb[t.len] = 0;
    var k: usize = 0;
    const st = if (make)
        core.RegCreateKeyExW(HKCU, @ptrCast(&nb), 0, null, 0, 0, null, &k, null)
    else
        core.RegOpenKeyExW(HKCU, @ptrCast(&nb), 0, 0, &k);
    return if (st == 0) k else null;
}

// THE RECORD: flags, persist, the time, the blob, then comment,
// alias and user name (UTF-16, each its length first)

fn put32(out: *std.ArrayListUnmanaged(u8), v: u32) !void {
    try out.appendSlice(a, &std.mem.toBytes(std.mem.nativeToLittle(u32, v)));
}

fn putText(out: *std.ArrayListUnmanaged(u8), p: ?[*:0]const u16) !void {
    const n = wlen(p);
    try put32(out, @intCast(n));
    if (n > 0) try out.appendSlice(a, std.mem.sliceAsBytes(p.?[0..n]));
}

const Record = struct {
    flags: u32,
    persist: u32,
    time: [2]u32,
    blob: []const u8,
    texts: [3][]align(1) const u16,
};

fn decode(d: []const u8) ?Record {
    var at: usize = 0;
    const take = struct {
        fn f(b: []const u8, p: *usize, n: usize) ?[]const u8 {
            if (p.* + n > b.len) return null;
            defer p.* += n;
            return b[p.*..][0..n];
        }
    }.f;
    const u = struct {
        fn f(b: []const u8) u32 {
            return std.mem.readInt(u32, b[0..4], .little);
        }
    }.f;
    var r: Record = undefined;
    r.flags = u(take(d, &at, 4) orelse return null);
    r.persist = u(take(d, &at, 4) orelse return null);
    r.time[0] = u(take(d, &at, 4) orelse return null);
    r.time[1] = u(take(d, &at, 4) orelse return null);
    const bl = u(take(d, &at, 4) orelse return null);
    r.blob = take(d, &at, bl) orelse return null;
    for (&r.texts) |*t| {
        const n = u(take(d, &at, 4) orelse return null);
        t.* = std.mem.bytesAsSlice(u16, take(d, &at, n * 2) orelse return null);
    }
    return r;
}

// The block's size for a record and its target
fn sizeOf(r: Record, target_len: usize) usize {
    var n = std.mem.alignForward(usize, @sizeOf(Cred), 2) + r.blob.len;
    n = std.mem.alignForward(usize, n, 2) + (target_len + 1) * 2;
    for (r.texts) |t| n += (t.len + 1) * 2;
    return n;
}

// Laid out at p: the Cred, its blob, its texts
fn layOut(p: [*]u8, kind: u32, target: []align(1) const u16, r: Record) *Cred {
    const c: *Cred = @ptrCast(@alignCast(p));
    var at = std.mem.alignForward(usize, @sizeOf(Cred), 2);
    @memcpy(p[at .. at + r.blob.len], r.blob);
    const blob = p + at;
    at = std.mem.alignForward(usize, at + r.blob.len, 2);
    var strs: [4]?[*:0]u16 = undefined;
    const all = [4][]align(1) const u16{ target, r.texts[0], r.texts[1], r.texts[2] };
    for (all, 0..) |t, i| {
        const w: [*]u16 = @ptrCast(@alignCast(p + at));
        for (t, 0..) |ch, j| w[j] = ch;
        w[t.len] = 0;
        strs[i] = if (i > 0 and t.len == 0) null else @ptrCast(w);
        at += (t.len + 1) * 2;
    }
    c.* = .{
        .Flags = r.flags,
        .Type = kind,
        .TargetName = strs[0],
        .Comment = strs[1],
        .LastWritten = r.time,
        .CredentialBlobSize = @intCast(r.blob.len),
        .CredentialBlob = if (r.blob.len > 0) blob else null,
        .Persist = r.persist,
        .AttributeCount = 0,
        .Attributes = null,
        .TargetAlias = strs[2],
        .UserName = strs[3],
    };
    return c;
}

// A block of words, its first the count (for CredFree)
fn block(bytes: usize) ?[*]u8 {
    const words = (bytes + @sizeOf(usize) - 1) / @sizeOf(usize) + 1;
    const m = a.alloc(usize, words) catch return null;
    m[0] = words;
    return @ptrCast(m.ptr + 1);
}

pub fn CredFree(p: ?*anyopaque) callconv(cc) void {
    const w: [*]usize = @ptrCast(@alignCast(p orelse return));
    const base = w - 1;
    a.free(base[0..base[0]]);
}

fn serialize(out: *std.ArrayListUnmanaged(u8), c: *align(1) const Cred, ft: [2]u32, blob: []const u8) !void {
    try put32(out, c.Flags);
    try put32(out, c.Persist);
    try put32(out, ft[0]);
    try put32(out, ft[1]);
    try put32(out, @intCast(blob.len));
    try out.appendSlice(a, blob);
    try putText(out, c.Comment);
    try putText(out, c.TargetAlias);
    try putText(out, c.UserName);
}

pub fn CredWriteW(cred: ?*const anyopaque, flags: u32) callconv(cc) i32 {
    const c: *align(1) const Cred = @ptrCast(cred orelse return fail(E_INVALID_PARAMETER));
    if (c.TargetName == null or c.Type == 0 or c.Type > 7 or c.CredentialBlobSize > max_blob) return fail(E_INVALID_PARAMETER);
    if (flags & ~@as(u32, 1) != 0) return fail(E_INVALID_FLAGS);
    const k = typeKey(c.Type, true) orelse return fail(E_NO_SUCH_LOGON_SESSION);
    defer _ = core.RegCloseKey(k);
    // CRED_PRESERVE_CREDENTIAL_BLOB (1), the old blob kept:
    var old: [max_blob + 1024]u8 = undefined;
    var old_blob: []const u8 = if (c.CredentialBlob) |b| b[0..c.CredentialBlobSize] else "";
    if (flags & 1 != 0) {
        var size: u32 = old.len;
        if (core.RegQueryValueExW(k, c.TargetName, null, null, &old, &size) == 0) {
            if (decode(old[0..size])) |r| old_blob = r.blob;
        }
    }
    var ft: [2]u32 = .{ 0, 0 };
    if (core.kernelTable()) |kt| kt.GetSystemTimeAsFileTime(@ptrCast(&ft));
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer {
        std.crypto.secureZero(u8, out.items);
        out.deinit(a);
    }
    serialize(&out, c, ft, old_blob) catch return fail(8);
    const st = core.RegSetValueExW(k, c.TargetName, 0, REG_BINARY, out.items.ptr, @intCast(out.items.len));
    return if (st == 0) 1 else fail(@intCast(st));
}

pub fn CredReadW(target: ?[*:0]const u16, kind: u32, _: u32, out: ?*?*anyopaque) callconv(cc) i32 {
    const t = target orelse return fail(E_INVALID_PARAMETER);
    const o = out orelse return fail(E_INVALID_PARAMETER);
    const k = typeKey(kind, false) orelse return fail(E_NOT_FOUND);
    defer _ = core.RegCloseKey(k);
    var buf: [max_blob + 4096]u8 = undefined;
    defer std.crypto.secureZero(u8, &buf);
    var size: u32 = buf.len;
    if (core.RegQueryValueExW(k, t, null, null, &buf, &size) != 0) return fail(E_NOT_FOUND);
    const r = decode(buf[0..size]) orelse return fail(E_NOT_FOUND);
    const tl = std.mem.len(t);
    const p = block(sizeOf(r, tl)) orelse return fail(8);
    o.* = layOut(p, kind, t[0..tl], r);
    return 1;
}

pub fn CredDeleteW(target: ?[*:0]const u16, kind: u32, _: u32) callconv(cc) i32 {
    const t = target orelse return fail(E_INVALID_PARAMETER);
    const k = typeKey(kind, false) orelse return fail(E_NOT_FOUND);
    defer _ = core.RegCloseKey(k);
    if (core.RegDeleteValueW(k, t) != 0) return fail(E_NOT_FOUND);
    return 1;
}

// Every type's credentials whose targets match filter ("prefix*"
// or one name; none or CRED_ENUMERATE_ALL_CREDENTIALS: all): a
// block of pointers, then each
fn matches(filter: ?[*:0]const u16, name: []const u16) bool {
    const pat = filter orelse return true;
    const n = std.mem.len(pat);
    const fs = pat[0..n];
    const lower = struct {
        fn f(c: u16) u16 {
            return if (c < 128) std.ascii.toLower(@intCast(c)) else c;
        }
    }.f;
    const star = n > 0 and fs[n - 1] == '*';
    const want = if (star) fs[0 .. n - 1] else fs;
    if (name.len < want.len or (!star and name.len != want.len)) return false;
    for (want, name[0..want.len]) |x, y| if (lower(x) != lower(y)) return false;
    return true;
}

const Found = struct { kind: u32, name: []u16, data: []u8 };

pub fn CredEnumerateW(filter: ?[*:0]const u16, flags: u32, count: ?*u32, out: ?*?*anyopaque) callconv(cc) i32 {
    const cnt = count orelse return fail(E_INVALID_PARAMETER);
    const o = out orelse return fail(E_INVALID_PARAMETER);
    const f = if (flags & 1 != 0) null else filter;
    var found: std.ArrayListUnmanaged(Found) = .empty;
    defer {
        for (found.items) |x| {
            a.free(x.name);
            std.crypto.secureZero(u8, x.data);
            a.free(x.data);
        }
        found.deinit(a);
    }
    var kind: u32 = 1;
    while (kind <= 7) : (kind += 1) {
        const k = typeKey(kind, false) orelse continue;
        defer _ = core.RegCloseKey(k);
        var i: u32 = 0;
        while (true) : (i += 1) {
            var name: [512]u16 = undefined;
            var nl: u32 = name.len;
            var data: [max_blob + 4096]u8 = undefined;
            var dl: u32 = data.len;
            const st = core.RegEnumValueW(k, i, &name, &nl, null, null, &data, &dl);
            if (st == 259) break;
            if (st != 0) continue;
            if (!matches(f, name[0..nl]) or decode(data[0..dl]) == null) continue;
            const n = a.dupe(u16, name[0..nl]) catch return fail(8);
            const d = a.dupe(u8, data[0..dl]) catch {
                a.free(n);
                return fail(8);
            };
            std.crypto.secureZero(u8, &data);
            found.append(a, .{ .kind = kind, .name = n, .data = d }) catch {
                a.free(n);
                a.free(d);
                return fail(8);
            };
        }
    }
    if (found.items.len == 0) return fail(E_NOT_FOUND);
    const ptrs = found.items.len * @sizeOf(usize);
    var total: usize = ptrs;
    for (found.items) |x| total += std.mem.alignForward(usize, sizeOf(decode(x.data).?, x.name.len), @sizeOf(usize));
    const p = block(total) orelse return fail(8);
    const list: [*]*Cred = @ptrCast(@alignCast(p));
    var at = ptrs;
    for (found.items, 0..) |x, i| {
        const r = decode(x.data).?;
        list[i] = layOut(p + at, x.kind, x.name, r);
        at += std.mem.alignForward(usize, sizeOf(r, x.name.len), @sizeOf(usize));
    }
    cnt.* = @intCast(found.items.len);
    o.* = @ptrCast(list);
    return 1;
}
