// STRUCTURED STORAGE: compound files (MS-CFB). A document is read
// whole into a tree of storages and streams; it's written back, as
// version 3 (512-byte sectors, a mini stream for streams under 4096
// bytes), when the root commits or its last user lets go. Version 4
// (4096-byte sectors) is read too. Transacted mode works as direct
// mode here (Revert keeps what was written).
const std = @import("std");
const zdos = @import("zdos");
const b = @import("base.zig");
const streams = @import("streams.zig");
const cc = b.cc;
const GUID = b.GUID;
const HRESULT = b.HRESULT;
const STATSTG = streams.STATSTG;
const a = zdos.allocator;

const STG_E_FILENOTFOUND = b.hr(0x80030002);
const STG_E_ACCESSDENIED = b.hr(0x80030005);
const STG_E_INVALIDPOINTER = b.hr(0x80030009);
const STG_E_FILEALREADYEXISTS = b.hr(0x80030050);
const STG_E_INVALIDNAME = b.hr(0x800300FC);
const STG_E_INVALIDHEADER = b.hr(0x800300FB);
const STG_E_DOCFILECORRUPT = b.hr(0x80030109);
const STG_E_INVALIDFUNCTION = b.hr(0x80030001);
const STG_E_READFAULT = b.hr(0x8003001E);
const STG_E_WRITEFAULT = b.hr(0x8003001D);
const MK_E_INVALIDEXTENSION = b.hr(0x800401E6);

const STGM_WRITE: u32 = 0x1;
const STGM_READWRITE: u32 = 0x2;
const STGM_CREATE: u32 = 0x1000;
const STGM_DELETEONRELEASE: u32 = 0x04000000;

const signature = [8]u8{ 0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1 };
const FREESECT: u32 = 0xFFFFFFFF;
const ENDOFCHAIN: u32 = 0xFFFFFFFE;
const FATSECT: u32 = 0xFFFFFFFD;
const DIFSECT: u32 = 0xFFFFFFFC;
const NOSTREAM: u32 = 0xFFFFFFFF;
const cutoff = 4096;

// THE TREE

const Entry = struct {
    name: [32]u16 = @splat(0),
    name_len: usize = 0, // in units, without the 0
    kind: u8, // 1 storage, 2 stream, 5 root
    clsid: GUID = std.mem.zeroes(GUID),
    state: u32 = 0,
    ctime: u64 = 0,
    mtime: u64 = 0,
    children: std.ArrayListUnmanaged(*Entry) = .empty,
    data: std.ArrayListUnmanaged(u8) = .empty,
    parent: ?*Entry = null,

    fn nameOf(e: *const Entry) []const u16 {
        return e.name[0..e.name_len];
    }

    fn destroy(e: *Entry) void {
        for (e.children.items) |c| c.destroy();
        e.children.deinit(a);
        e.data.deinit(a);
        a.destroy(e);
    }

    fn find(e: *Entry, name: []const u16) ?usize {
        for (e.children.items, 0..) |c, i| if (sameName(c.nameOf(), name)) return i;
        return null;
    }
};

fn upper(c: u16) u16 {
    return zdos.win32.upper(c);
}

fn sameName(x: []const u16, y: []const u16) bool {
    if (x.len != y.len) return false;
    for (x, y) |p, q| if (upper(p) != upper(q)) return false;
    return true;
}

// MS-CFB's order: shorter names first, then by uppercase units
fn lessName(_: void, x: *Entry, y: *Entry) bool {
    if (x.name_len != y.name_len) return x.name_len < y.name_len;
    for (x.nameOf(), y.nameOf()) |p, q| {
        if (upper(p) != upper(q)) return upper(p) < upper(q);
    }
    return false;
}

fn newEntry(kind: u8, name: []const u16) ?*Entry {
    if (name.len == 0 or name.len > 31) return null;
    const e = a.create(Entry) catch return null;
    e.* = .{ .kind = kind };
    @memcpy(e.name[0..name.len], name);
    e.name_len = name.len;
    return e;
}

// THE DOCUMENT: its tree, where it lives, whether it changed

const Doc = struct {
    refs: u32 = 1,
    bytes: *anyopaque, // ILockBytes
    root: *Entry,
    writable: bool,
    dirty: bool = false,

    fn release(d: *Doc) void {
        if (b.decr(&d.refs) != 0) return;
        if (d.dirty and d.writable) _ = d.save();
        d.root.destroy();
        _ = b.release(d.bytes);
        a.destroy(d);
    }

    fn save(d: *Doc) HRESULT {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        defer out.deinit(a);
        serialize(d.root, &out) catch return b.E_OUTOFMEMORY;
        const wr = b.method(*const fn (*anyopaque, u64, ?*const anyopaque, u32, ?*u32) callconv(cc) HRESULT, d.bytes, 4);
        const set = b.method(*const fn (*anyopaque, u64) callconv(cc) HRESULT, d.bytes, 6);
        const flush = b.method(*const fn (*anyopaque) callconv(cc) HRESULT, d.bytes, 5);
        var put: u32 = 0;
        var r = wr(d.bytes, 0, out.items.ptr, @intCast(out.items.len), &put);
        if (r < 0) return r;
        r = set(d.bytes, out.items.len);
        if (r < 0) return r;
        _ = flush(d.bytes);
        d.dirty = false;
        return b.S_OK;
    }
};

// READING

const Reader = struct {
    lb: *anyopaque,
    sector_size: usize,
    fat: []u32,
    minifat: []u32,
    ministream: []u8,
    dir: []u8,

    fn readAt(r: *Reader, at: u64, buf: []u8) bool {
        const rd = b.method(*const fn (*anyopaque, u64, ?*anyopaque, u32, ?*u32) callconv(cc) HRESULT, r.lb, 3);
        var got: u32 = 0;
        if (rd(r.lb, at, buf.ptr, @intCast(buf.len), &got) < 0) return false;
        if (got < buf.len) @memset(buf[got..], 0);
        return true;
    }

    fn sectorOffset(r: *Reader, s: u32) u64 {
        return (@as(u64, s) + 1) * r.sector_size;
    }

    // A chain of whole sectors (regular FAT)
    fn chain(r: *Reader, start: u32, limit: usize) ?[]u8 {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        var s = start;
        var n: usize = 0;
        while (s != ENDOFCHAIN and s != FREESECT) : (n += 1) {
            if (s >= r.fat.len or n > r.fat.len or out.items.len >= limit) {
                out.deinit(a);
                return null;
            }
            const at = out.items.len;
            out.resize(a, at + r.sector_size) catch {
                out.deinit(a);
                return null;
            };
            if (!r.readAt(r.sectorOffset(s), out.items[at..])) {
                out.deinit(a);
                return null;
            }
            s = r.fat[s];
        }
        return out.toOwnedSlice(a) catch null;
    }

    fn miniChain(r: *Reader, start: u32, size: usize) ?[]u8 {
        const out = a.alloc(u8, size) catch return null;
        var s = start;
        var at: usize = 0;
        var n: usize = 0;
        while (at < size) : (n += 1) {
            if (s >= r.minifat.len or n > r.minifat.len) {
                a.free(out);
                return null;
            }
            const from = @as(usize, s) * 64;
            const k = @min(64, size - at);
            if (from + k > r.ministream.len) {
                a.free(out);
                return null;
            }
            @memcpy(out[at..][0..k], r.ministream[from..][0..k]);
            at += k;
            s = r.minifat[s];
        }
        return out;
    }
};

fn rd32(x: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, x[at..][0..4], .little);
}

fn rd64(x: []const u8, at: usize) u64 {
    return std.mem.readInt(u64, x[at..][0..8], .little);
}

fn load(lb: *anyopaque, out: **Entry) HRESULT {
    var hdr: [512]u8 = undefined;
    var r: Reader = .{ .lb = lb, .sector_size = 512, .fat = &.{}, .minifat = &.{}, .ministream = &.{}, .dir = &.{} };
    if (!r.readAt(0, &hdr)) return STG_E_READFAULT;
    if (!std.mem.eql(u8, hdr[0..8], &signature)) return STG_E_INVALIDHEADER;
    const shift = std.mem.readInt(u16, hdr[30..32], .little);
    if (shift != 9 and shift != 12) return STG_E_INVALIDHEADER;
    r.sector_size = @as(usize, 1) << @intCast(shift);
    const per = r.sector_size / 4;
    const fat_count = rd32(&hdr, 44);
    const first_dir = rd32(&hdr, 48);
    const first_minifat = rd32(&hdr, 60);
    const first_difat = rd32(&hdr, 68);
    const difat_count = rd32(&hdr, 72);
    if (fat_count > 1 << 20) return STG_E_DOCFILECORRUPT;
    // the FAT's sectors, 109 in the header, the rest in DIFAT sectors:
    var fat_secs: std.ArrayListUnmanaged(u32) = .empty;
    defer fat_secs.deinit(a);
    for (0..109) |i| {
        const s = rd32(&hdr, 76 + i * 4);
        if (s != FREESECT and fat_secs.items.len < fat_count) fat_secs.append(a, s) catch return b.E_OUTOFMEMORY;
    }
    var ds = first_difat;
    var guard: u32 = 0;
    const tmp = a.alloc(u8, r.sector_size) catch return b.E_OUTOFMEMORY;
    defer a.free(tmp);
    while (ds != ENDOFCHAIN and ds != FREESECT and guard < difat_count + 1) : (guard += 1) {
        if (!r.readAt(r.sectorOffset(ds), tmp)) return STG_E_READFAULT;
        for (0..per - 1) |i| {
            const s = rd32(tmp, i * 4);
            if (s != FREESECT and fat_secs.items.len < fat_count) fat_secs.append(a, s) catch return b.E_OUTOFMEMORY;
        }
        ds = rd32(tmp, (per - 1) * 4);
    }
    const fat = a.alloc(u32, fat_secs.items.len * per) catch return b.E_OUTOFMEMORY;
    defer a.free(fat);
    for (fat_secs.items, 0..) |s, i| {
        if (!r.readAt(r.sectorOffset(s), tmp)) return STG_E_READFAULT;
        for (0..per) |k| fat[i * per + k] = rd32(tmp, k * 4);
    }
    r.fat = fat;
    const dir = r.chain(first_dir, 64 << 20) orelse return STG_E_DOCFILECORRUPT;
    defer a.free(dir);
    r.dir = dir;
    if (dir.len < 128 or dir[66] != 5) return STG_E_DOCFILECORRUPT;
    // the mini FAT and the mini stream (the root entry's data):
    var minifat_raw: []u8 = &.{};
    defer if (minifat_raw.len > 0) a.free(minifat_raw);
    if (first_minifat != ENDOFCHAIN and first_minifat != FREESECT) {
        minifat_raw = r.chain(first_minifat, 64 << 20) orelse return STG_E_DOCFILECORRUPT;
    }
    const minifat = a.alloc(u32, minifat_raw.len / 4) catch return b.E_OUTOFMEMORY;
    defer a.free(minifat);
    for (minifat, 0..) |*m, i| m.* = rd32(minifat_raw, i * 4);
    r.minifat = minifat;
    const root_start = rd32(dir, 116);
    var ministream: []u8 = &.{};
    defer if (ministream.len > 0) a.free(ministream);
    if (root_start != ENDOFCHAIN and root_start != FREESECT) {
        ministream = r.chain(root_start, 1 << 30) orelse return STG_E_DOCFILECORRUPT;
    }
    r.ministream = ministream;
    const root = entryAt(&r, 0, null, 0) orelse return STG_E_DOCFILECORRUPT;
    out.* = root;
    return b.S_OK;
}

// Entry i and, for storages, what is under it
fn entryAt(r: *Reader, i: u32, parent: ?*Entry, depth: u32) ?*Entry {
    if (depth > 64 or (@as(usize, i) + 1) * 128 > r.dir.len) return null;
    const x = r.dir[@as(usize, i) * 128 ..][0..128];
    const name_bytes = std.mem.readInt(u16, x[64..66], .little);
    const units = @min(@as(usize, name_bytes / 2), 32) -| 1;
    const e = a.create(Entry) catch return null;
    e.* = .{ .kind = x[66], .parent = parent };
    for (0..units) |k| e.name[k] = std.mem.readInt(u16, x[k * 2 ..][0..2], .little);
    e.name_len = units;
    @memcpy(std.mem.asBytes(&e.clsid), x[80..96]);
    e.state = rd32(x, 96);
    e.ctime = rd64(x, 100);
    e.mtime = rd64(x, 108);
    const start = rd32(x, 116);
    var size: u64 = rd64(x, 120);
    if (r.sector_size == 512) size &= 0xFFFFFFFF;
    if (e.kind == 2) {
        const data = if (size < cutoff) r.miniChain(start, @intCast(size)) else blk: {
            const all = r.chain(start, @intCast(size + r.sector_size)) orelse break :blk null;
            if (all.len < size) {
                a.free(all);
                break :blk null;
            }
            break :blk all;
        };
        if (data) |dd| {
            e.data.appendSlice(a, dd[0..@intCast(size)]) catch {};
            a.free(dd);
        } else {
            a.destroy(e);
            return null;
        }
    }
    if (e.kind == 1 or e.kind == 5) {
        const child = rd32(x, 76);
        var seen: u32 = 0;
        walk(r, child, e, depth, &seen);
    }
    return e;
}

// The red-black tree of a storage's children, in order
fn walk(r: *Reader, i: u32, parent: *Entry, depth: u32, seen: *u32) void {
    if (i == NOSTREAM or seen.* > 100000 or (@as(usize, i) + 1) * 128 > r.dir.len) return;
    seen.* += 1;
    const x = r.dir[@as(usize, i) * 128 ..][0..128];
    walk(r, rd32(x, 68), parent, depth, seen);
    if (entryAt(r, i, parent, depth + 1)) |e| parent.children.append(a, e) catch e.destroy();
    walk(r, rd32(x, 72), parent, depth, seen);
}

// WRITING

const Flat = struct { e: *Entry, left: u32 = NOSTREAM, right: u32 = NOSTREAM, child: u32 = NOSTREAM, red: bool = false, start: u32 = ENDOFCHAIN, size: usize = 0 };

// A storage's children as a balanced tree in flat (their indexes):
// the middle one returned; the deepest level red, so every path has
// the same number of black nodes
fn tree(flat: []Flat, idx: []const u32, depth: u32, deepest: u32) u32 {
    if (idx.len == 0) return NOSTREAM;
    const mid = idx.len / 2;
    const me = idx[mid];
    flat[me].left = tree(flat, idx[0..mid], depth + 1, deepest);
    flat[me].right = tree(flat, idx[mid + 1 ..], depth + 1, deepest);
    flat[me].red = depth == deepest and deepest > 0;
    return me;
}

fn treeDepth(n: usize) u32 {
    var d: u32 = 0;
    var k = n;
    while (k > 1) : (k /= 2) d += 1;
    return d;
}

fn flatten(e: *Entry, flat: *std.ArrayListUnmanaged(Flat)) !u32 {
    const me: u32 = @intCast(flat.items.len);
    try flat.append(a, .{ .e = e });
    if (e.kind != 2 and e.children.items.len > 0) {
        const kids = try a.dupe(*Entry, e.children.items);
        defer a.free(kids);
        std.mem.sort(*Entry, kids, {}, lessName);
        var idx = try a.alloc(u32, kids.len);
        defer a.free(idx);
        for (kids, 0..) |c, i| idx[i] = try flatten(c, flat);
        const deepest = treeDepth(kids.len);
        // a perfect tree (2^k - 1 nodes) needs no red level:
        const perfect = std.math.isPowerOfTwo(kids.len + 1);
        flat.items[me].child = tree(flat.items, idx, 0, if (perfect) 0 else deepest);
    }
    return me;
}

fn put32(x: []u8, at: usize, v: u32) void {
    std.mem.writeInt(u32, x[at..][0..4], v, .little);
}

fn serialize(root: *Entry, out: *std.ArrayListUnmanaged(u8)) !void {
    var flat: std.ArrayListUnmanaged(Flat) = .empty;
    defer flat.deinit(a);
    _ = try flatten(root, &flat);
    // the mini stream, small streams in 64-byte pieces:
    var mini: std.ArrayListUnmanaged(u8) = .empty;
    defer mini.deinit(a);
    var minifat: std.ArrayListUnmanaged(u32) = .empty;
    defer minifat.deinit(a);
    var big_secs: usize = 0;
    for (flat.items) |*f| {
        if (f.e.kind != 2) continue;
        const n = f.e.data.items.len;
        f.size = n;
        if (n == 0) continue;
        if (n < cutoff) {
            const first: u32 = @intCast(minifat.items.len);
            const pieces = (n + 63) / 64;
            for (0..pieces) |k| try minifat.append(a, if (k + 1 == pieces) ENDOFCHAIN else first + @as(u32, @intCast(k)) + 1);
            f.start = first;
            try mini.appendSlice(a, f.e.data.items);
            try mini.appendNTimes(a, 0, pieces * 64 - n);
        } else big_secs += (n + 511) / 512;
    }
    const dir_secs = (flat.items.len * 128 + 511) / 512;
    const minifat_secs = (minifat.items.len * 4 + 511) / 512;
    const mini_secs = (mini.items.len + 511) / 512;
    const data_secs = dir_secs + minifat_secs + mini_secs + big_secs;
    var fat_secs: usize = 1;
    var difat_secs: usize = 0;
    while (true) {
        difat_secs = if (fat_secs > 109) (fat_secs - 109 + 126) / 127 else 0;
        if ((data_secs + fat_secs + difat_secs) <= fat_secs * 128) break;
        fat_secs += 1;
    }
    const total = fat_secs + difat_secs + data_secs;
    var fat = try a.alloc(u32, fat_secs * 128);
    defer a.free(fat);
    @memset(fat, FREESECT);
    var next: u32 = 0;
    for (0..fat_secs) |_| {
        fat[next] = FATSECT;
        next += 1;
    }
    const first_difat = next;
    for (0..difat_secs) |_| {
        fat[next] = DIFSECT;
        next += 1;
    }
    const chainOf = struct {
        fn f(t: []u32, at: *u32, n: usize) u32 {
            if (n == 0) return ENDOFCHAIN;
            const start = at.*;
            for (0..n) |k| t[start + k] = if (k + 1 == n) ENDOFCHAIN else start + @as(u32, @intCast(k)) + 1;
            at.* += @intCast(n);
            return start;
        }
    }.f;
    const first_dir = chainOf(fat, &next, dir_secs);
    const first_minifat = chainOf(fat, &next, minifat_secs);
    const mini_start = chainOf(fat, &next, mini_secs);
    for (flat.items) |*f| {
        if (f.e.kind == 2 and f.size >= cutoff) f.start = chainOf(fat, &next, (f.size + 511) / 512);
    }
    flat.items[0].start = mini_start;
    flat.items[0].size = mini.items.len;
    std.debug.assert(next == total);
    // the bytes, the header, then the sectors in their order:
    try out.resize(a, (total + 1) * 512);
    const x = out.items;
    @memset(x, 0);
    @memcpy(x[0..8], &signature);
    std.mem.writeInt(u16, x[24..26], 0x003E, .little);
    std.mem.writeInt(u16, x[26..28], 0x0003, .little);
    std.mem.writeInt(u16, x[28..30], 0xFFFE, .little);
    std.mem.writeInt(u16, x[30..32], 9, .little);
    std.mem.writeInt(u16, x[32..34], 6, .little);
    put32(x, 44, @intCast(fat_secs));
    put32(x, 48, first_dir);
    put32(x, 56, cutoff);
    put32(x, 60, if (minifat_secs > 0) first_minifat else ENDOFCHAIN);
    put32(x, 64, @intCast(minifat_secs));
    put32(x, 68, if (difat_secs > 0) first_difat else ENDOFCHAIN);
    put32(x, 72, @intCast(difat_secs));
    for (0..109) |i| put32(x, 76 + i * 4, if (i < fat_secs) @intCast(i) else FREESECT);
    const sec = struct {
        fn at(buf: []u8, s: usize) []u8 {
            return buf[(s + 1) * 512 ..][0..512];
        }
    }.at;
    for (0..fat_secs) |s| {
        for (0..128) |k| put32(sec(x, s), k * 4, fat[s * 128 + k]);
    }
    for (0..difat_secs) |d| {
        const p = sec(x, first_difat + d);
        for (0..127) |k| {
            const fs = 109 + d * 127 + k;
            put32(p, k * 4, if (fs < fat_secs) @intCast(fs) else FREESECT);
        }
        put32(p, 508, if (d + 1 < difat_secs) @as(u32, @intCast(first_difat + d + 1)) else ENDOFCHAIN);
    }
    // the directory:
    for (0..dir_secs * 4) |i| {
        const d = x[(first_dir + 1) * 512 + i * 128 ..][0..128];
        if (i >= flat.items.len) {
            put32(d, 68, NOSTREAM);
            put32(d, 72, NOSTREAM);
            put32(d, 76, NOSTREAM);
            continue;
        }
        const f = flat.items[i];
        for (f.e.nameOf(), 0..) |c, k| std.mem.writeInt(u16, d[k * 2 ..][0..2], c, .little);
        std.mem.writeInt(u16, d[64..66], @intCast((f.e.name_len + 1) * 2), .little);
        d[66] = f.e.kind;
        d[67] = if (f.red) 0 else 1;
        put32(d, 68, f.left);
        put32(d, 72, f.right);
        put32(d, 76, f.child);
        @memcpy(d[80..96], std.mem.asBytes(&f.e.clsid));
        put32(d, 96, f.e.state);
        if (f.e.kind != 5) {
            std.mem.writeInt(u64, d[100..108], f.e.ctime, .little);
            std.mem.writeInt(u64, d[108..116], f.e.mtime, .little);
        }
        const stream_like = f.e.kind == 2 or f.e.kind == 5;
        put32(d, 116, if (stream_like and f.size > 0) f.start else if (stream_like) ENDOFCHAIN else 0);
        std.mem.writeInt(u64, d[120..128], if (stream_like) f.size else 0, .little);
    }
    for (minifat.items, 0..) |m, i| put32(x, (first_minifat + 1) * 512 + i * 4, m);
    if (minifat_secs > 0) {
        var i = minifat.items.len;
        while (i < minifat_secs * 128) : (i += 1) put32(x, (first_minifat + 1) * 512 + i * 4, FREESECT);
    }
    if (mini.items.len > 0) @memcpy(x[(mini_start + 1) * 512 ..][0..mini.items.len], mini.items);
    for (flat.items) |f| {
        if (f.e.kind == 2 and f.size >= cutoff) @memcpy(x[(f.start + 1) * 512 ..][0..f.size], f.e.data.items);
    }
}

// IStorage

pub const StorageVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    CreateStream: *const fn (*anyopaque, ?[*:0]const u16, u32, u32, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    OpenStream: *const fn (*anyopaque, ?[*:0]const u16, ?*anyopaque, u32, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    CreateStorage: *const fn (*anyopaque, ?[*:0]const u16, u32, u32, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    OpenStorage: *const fn (*anyopaque, ?[*:0]const u16, ?*anyopaque, u32, ?*anyopaque, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    CopyTo: *const fn (*anyopaque, u32, ?*const GUID, ?*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    MoveElementTo: *const fn (*anyopaque, ?[*:0]const u16, ?*anyopaque, ?[*:0]const u16, u32) callconv(cc) HRESULT,
    Commit: *const fn (*anyopaque, u32) callconv(cc) HRESULT,
    Revert: *const fn (*anyopaque) callconv(cc) HRESULT,
    EnumElements: *const fn (*anyopaque, u32, ?*anyopaque, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    DestroyElement: *const fn (*anyopaque, ?[*:0]const u16) callconv(cc) HRESULT,
    RenameElement: *const fn (*anyopaque, ?[*:0]const u16, ?[*:0]const u16) callconv(cc) HRESULT,
    SetElementTimes: *const fn (*anyopaque, ?[*:0]const u16, ?*const u64, ?*const u64, ?*const u64) callconv(cc) HRESULT,
    SetClass: *const fn (*anyopaque, ?*const GUID) callconv(cc) HRESULT,
    SetStateBits: *const fn (*anyopaque, u32, u32) callconv(cc) HRESULT,
    Stat: *const fn (*anyopaque, *STATSTG, u32) callconv(cc) HRESULT,
};

const Storage = extern struct {
    vtbl: *const StorageVtbl = &storage_vtbl,
    refs: u32 = 1,
    doc: *Doc,
    e: *Entry,
    mode: u32,

    fn of(p: *anyopaque) *Storage {
        return @ptrCast(@alignCast(p));
    }

    fn writable(s: *Storage) bool {
        return s.doc.writable;
    }
};

const storage_vtbl: StorageVtbl = .{
    .QueryInterface = stQuery,
    .AddRef = stAddRef,
    .Release = stRelease,
    .CreateStream = stCreateStream,
    .OpenStream = stOpenStream,
    .CreateStorage = stCreateStorage,
    .OpenStorage = stOpenStorage,
    .CopyTo = stCopyTo,
    .MoveElementTo = stMoveElementTo,
    .Commit = stCommit,
    .Revert = stRevert,
    .EnumElements = stEnum,
    .DestroyElement = stDestroy,
    .RenameElement = stRename,
    .SetElementTimes = stTimes,
    .SetClass = stSetClass,
    .SetStateBits = stStateBits,
    .Stat = stStat,
};

fn newStorage(doc: *Doc, e: *Entry, mode: u32) ?*Storage {
    const s = a.create(Storage) catch return null;
    _ = b.incr(&doc.refs);
    s.* = .{ .doc = doc, .e = e, .mode = mode };
    return s;
}

fn stQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, b.IID_IStorage)) {
        _ = stAddRef(p);
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn stAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&Storage.of(p).refs);
}

fn stRelease(p: *anyopaque) callconv(cc) u32 {
    const s = Storage.of(p);
    const n = b.decr(&s.refs);
    if (n == 0) {
        s.doc.release();
        a.destroy(s);
    }
    return n;
}

fn nameArg(n: ?[*:0]const u16) ?[]const u16 {
    const s = std.mem.span(n orelse return null);
    if (s.len == 0 or s.len > 31) return null;
    for (s) |c| if (c == '/' or c == '\\' or c == ':' or c == '!') return null;
    return s;
}

fn now() u64 {
    var ft: zdos.kernel_api.FILETIME = .{};
    if (b.K()) |k| k.GetSystemTimeAsFileTime(&ft);
    return @as(u64, ft.dwHighDateTime) << 32 | ft.dwLowDateTime;
}

fn stCreateStream(p: *anyopaque, name: ?[*:0]const u16, mode: u32, _: u32, _: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const s = Storage.of(p);
    const o = out orelse return STG_E_INVALIDPOINTER;
    o.* = null;
    if (!s.writable()) return STG_E_ACCESSDENIED;
    const n = nameArg(name) orelse return STG_E_INVALIDNAME;
    var e: *Entry = undefined;
    if (s.e.find(n)) |i| {
        if (mode & STGM_CREATE == 0) return STG_E_FILEALREADYEXISTS;
        e = s.e.children.items[i];
        if (e.kind != 2) {
            e.destroy();
            const ne = newEntry(2, n) orelse return b.E_OUTOFMEMORY;
            ne.parent = s.e;
            s.e.children.items[i] = ne;
            e = ne;
        } else e.data.clearRetainingCapacity();
    } else {
        e = newEntry(2, n) orelse return b.E_OUTOFMEMORY;
        e.parent = s.e;
        s.e.children.append(a, e) catch {
            e.destroy();
            return b.E_OUTOFMEMORY;
        };
    }
    s.doc.dirty = true;
    o.* = newStream(s.doc, e) orelse return b.E_OUTOFMEMORY;
    return b.S_OK;
}

fn stOpenStream(p: *anyopaque, name: ?[*:0]const u16, _: ?*anyopaque, _: u32, _: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const s = Storage.of(p);
    const o = out orelse return STG_E_INVALIDPOINTER;
    o.* = null;
    const n = std.mem.span(name orelse return STG_E_INVALIDNAME);
    const i = s.e.find(n) orelse return STG_E_FILENOTFOUND;
    const e = s.e.children.items[i];
    if (e.kind != 2) return STG_E_FILENOTFOUND;
    o.* = newStream(s.doc, e) orelse return b.E_OUTOFMEMORY;
    return b.S_OK;
}

fn stCreateStorage(p: *anyopaque, name: ?[*:0]const u16, mode: u32, _: u32, _: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const s = Storage.of(p);
    const o = out orelse return STG_E_INVALIDPOINTER;
    o.* = null;
    if (!s.writable()) return STG_E_ACCESSDENIED;
    const n = nameArg(name) orelse return STG_E_INVALIDNAME;
    if (s.e.find(n)) |i| {
        if (mode & STGM_CREATE == 0) return STG_E_FILEALREADYEXISTS;
        s.e.children.orderedRemove(i).destroy();
    }
    const e = newEntry(1, n) orelse return b.E_OUTOFMEMORY;
    e.parent = s.e;
    e.ctime = now();
    e.mtime = e.ctime;
    s.e.children.append(a, e) catch {
        e.destroy();
        return b.E_OUTOFMEMORY;
    };
    s.doc.dirty = true;
    o.* = newStorage(s.doc, e, mode) orelse return b.E_OUTOFMEMORY;
    return b.S_OK;
}

fn stOpenStorage(p: *anyopaque, name: ?[*:0]const u16, _: ?*anyopaque, mode: u32, _: ?*anyopaque, _: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const s = Storage.of(p);
    const o = out orelse return STG_E_INVALIDPOINTER;
    o.* = null;
    const n = std.mem.span(name orelse return STG_E_INVALIDNAME);
    const i = s.e.find(n) orelse return STG_E_FILENOTFOUND;
    const e = s.e.children.items[i];
    if (e.kind != 1) return STG_E_FILENOTFOUND;
    o.* = newStorage(s.doc, e, mode) orelse return b.E_OUTOFMEMORY;
    return b.S_OK;
}

fn copyEntry(e: *const Entry) ?*Entry {
    const c = newEntry(e.kind, e.nameOf()) orelse return null;
    c.clsid = e.clsid;
    c.state = e.state;
    c.ctime = e.ctime;
    c.mtime = e.mtime;
    c.data.appendSlice(a, e.data.items) catch {
        c.destroy();
        return null;
    };
    for (e.children.items) |k| {
        const kc = copyEntry(k) orelse {
            c.destroy();
            return null;
        };
        kc.parent = c;
        c.children.append(a, kc) catch {
            kc.destroy();
            c.destroy();
            return null;
        };
    }
    return c;
}

// Into another storage of these only (others: E_NOTIMPL)
fn stCopyTo(p: *anyopaque, _: u32, _: ?*const GUID, _: ?*anyopaque, dst: ?*anyopaque) callconv(cc) HRESULT {
    const s = Storage.of(p);
    const d = dst orelse return STG_E_INVALIDPOINTER;
    if (@intFromPtr(b.vtbl(d)) != @intFromPtr(&storage_vtbl)) return b.E_NOTIMPL;
    const t = Storage.of(d);
    if (!t.writable()) return STG_E_ACCESSDENIED;
    t.e.clsid = s.e.clsid;
    for (s.e.children.items) |k| {
        if (t.e.find(k.nameOf())) |i| t.e.children.orderedRemove(i).destroy();
        const c = copyEntry(k) orelse return b.E_OUTOFMEMORY;
        c.parent = t.e;
        t.e.children.append(a, c) catch {
            c.destroy();
            return b.E_OUTOFMEMORY;
        };
    }
    t.doc.dirty = true;
    return b.S_OK;
}

// STGMOVE_MOVE 0, STGMOVE_COPY 1
fn stMoveElementTo(p: *anyopaque, name: ?[*:0]const u16, dst: ?*anyopaque, new_name: ?[*:0]const u16, flags: u32) callconv(cc) HRESULT {
    const s = Storage.of(p);
    const d = dst orelse return STG_E_INVALIDPOINTER;
    if (@intFromPtr(b.vtbl(d)) != @intFromPtr(&storage_vtbl)) return b.E_NOTIMPL;
    const t = Storage.of(d);
    const n = std.mem.span(name orelse return STG_E_INVALIDNAME);
    const nn = nameArg(new_name) orelse return STG_E_INVALIDNAME;
    const i = s.e.find(n) orelse return STG_E_FILENOTFOUND;
    const c = copyEntry(s.e.children.items[i]) orelse return b.E_OUTOFMEMORY;
    @memset(&c.name, 0);
    @memcpy(c.name[0..nn.len], nn);
    c.name_len = nn.len;
    if (t.e.find(nn)) |k| t.e.children.orderedRemove(k).destroy();
    c.parent = t.e;
    t.e.children.append(a, c) catch {
        c.destroy();
        return b.E_OUTOFMEMORY;
    };
    t.doc.dirty = true;
    if (flags & 1 == 0) {
        s.e.children.orderedRemove(i).destroy();
        s.doc.dirty = true;
    }
    return b.S_OK;
}

fn stCommit(p: *anyopaque, _: u32) callconv(cc) HRESULT {
    const s = Storage.of(p);
    if (!s.writable()) return b.S_OK;
    return s.doc.save();
}

fn stRevert(_: *anyopaque) callconv(cc) HRESULT {
    return b.S_OK;
}

fn stDestroy(p: *anyopaque, name: ?[*:0]const u16) callconv(cc) HRESULT {
    const s = Storage.of(p);
    if (!s.writable()) return STG_E_ACCESSDENIED;
    const n = std.mem.span(name orelse return STG_E_INVALIDNAME);
    const i = s.e.find(n) orelse return STG_E_FILENOTFOUND;
    s.e.children.orderedRemove(i).destroy();
    s.doc.dirty = true;
    return b.S_OK;
}

fn stRename(p: *anyopaque, old: ?[*:0]const u16, new: ?[*:0]const u16) callconv(cc) HRESULT {
    const s = Storage.of(p);
    if (!s.writable()) return STG_E_ACCESSDENIED;
    const o = std.mem.span(old orelse return STG_E_INVALIDNAME);
    const n = nameArg(new) orelse return STG_E_INVALIDNAME;
    const i = s.e.find(o) orelse return STG_E_FILENOTFOUND;
    if (s.e.find(n) != null) return STG_E_FILEALREADYEXISTS;
    const e = s.e.children.items[i];
    @memset(&e.name, 0);
    @memcpy(e.name[0..n.len], n);
    e.name_len = n.len;
    s.doc.dirty = true;
    return b.S_OK;
}

fn stTimes(p: *anyopaque, name: ?[*:0]const u16, ctime: ?*const u64, _: ?*const u64, mtime: ?*const u64) callconv(cc) HRESULT {
    const s = Storage.of(p);
    var e = s.e;
    if (name) |nm| {
        const i = s.e.find(std.mem.span(nm)) orelse return STG_E_FILENOTFOUND;
        e = s.e.children.items[i];
    }
    if (ctime) |t| e.ctime = t.*;
    if (mtime) |t| e.mtime = t.*;
    s.doc.dirty = true;
    return b.S_OK;
}

fn stSetClass(p: *anyopaque, clsid: ?*const GUID) callconv(cc) HRESULT {
    const s = Storage.of(p);
    if (!s.writable()) return STG_E_ACCESSDENIED;
    s.e.clsid = (clsid orelse return STG_E_INVALIDPOINTER).*;
    s.doc.dirty = true;
    return b.S_OK;
}

fn stStateBits(p: *anyopaque, bits: u32, mask: u32) callconv(cc) HRESULT {
    const s = Storage.of(p);
    s.e.state = (s.e.state & ~mask) | (bits & mask);
    s.doc.dirty = true;
    return b.S_OK;
}

fn statOf(e: *const Entry, st: *STATSTG, flag: u32, mode: u32) void {
    st.* = .{
        .type = if (e.kind == 2) streams.STGTY_STREAM else streams.STGTY_STORAGE,
        .cbSize = e.data.items.len,
        .mtime = e.mtime,
        .ctime = e.ctime,
        .grfMode = mode,
        .clsid = e.clsid,
        .grfStateBits = e.state,
    };
    if (flag & streams.STATFLAG_NONAME == 0) st.pwcsName = b.dupWide(e.nameOf());
}

fn stStat(p: *anyopaque, st: *STATSTG, flag: u32) callconv(cc) HRESULT {
    const s = Storage.of(p);
    statOf(s.e, st, flag, s.mode);
    return b.S_OK;
}

// IEnumSTATSTG over a storage's children (a snapshot of their names)

const EnumVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    Next: *const fn (*anyopaque, u32, [*]STATSTG, ?*u32) callconv(cc) HRESULT,
    Skip: *const fn (*anyopaque, u32) callconv(cc) HRESULT,
    Reset: *const fn (*anyopaque) callconv(cc) HRESULT,
    Clone: *const fn (*anyopaque, *?*anyopaque) callconv(cc) HRESULT,
};

const Enum = extern struct {
    vtbl: *const EnumVtbl = &enum_vtbl,
    refs: u32 = 1,
    st: *Storage,
    at: usize = 0,

    fn of(p: *anyopaque) *Enum {
        return @ptrCast(@alignCast(p));
    }
};

const enum_vtbl: EnumVtbl = .{
    .QueryInterface = enQuery,
    .AddRef = enAddRef,
    .Release = enRelease,
    .Next = enNext,
    .Skip = enSkip,
    .Reset = enReset,
    .Clone = enClone,
};

fn stEnum(p: *anyopaque, _: u32, _: ?*anyopaque, _: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return STG_E_INVALIDPOINTER;
    const e = a.create(Enum) catch return b.E_OUTOFMEMORY;
    _ = stAddRef(p);
    e.* = .{ .st = Storage.of(p) };
    o.* = e;
    return b.S_OK;
}

fn enQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, b.IID_IEnumSTATSTG)) {
        _ = enAddRef(p);
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn enAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&Enum.of(p).refs);
}

fn enRelease(p: *anyopaque) callconv(cc) u32 {
    const e = Enum.of(p);
    const n = b.decr(&e.refs);
    if (n == 0) {
        _ = stRelease(e.st);
        a.destroy(e);
    }
    return n;
}

fn enNext(p: *anyopaque, n: u32, out: [*]STATSTG, got: ?*u32) callconv(cc) HRESULT {
    const e = Enum.of(p);
    var k: u32 = 0;
    const kids = e.st.e.children.items;
    while (k < n and e.at < kids.len) : (k += 1) {
        statOf(kids[e.at], &out[k], 0, 0);
        e.at += 1;
    }
    if (got) |g| g.* = k;
    return if (k == n) b.S_OK else b.S_FALSE;
}

fn enSkip(p: *anyopaque, n: u32) callconv(cc) HRESULT {
    const e = Enum.of(p);
    e.at += n;
    return if (e.at <= e.st.e.children.items.len) b.S_OK else b.S_FALSE;
}

fn enReset(p: *anyopaque) callconv(cc) HRESULT {
    Enum.of(p).at = 0;
    return b.S_OK;
}

fn enClone(p: *anyopaque, out: *?*anyopaque) callconv(cc) HRESULT {
    const e = Enum.of(p);
    const c = a.create(Enum) catch return b.E_OUTOFMEMORY;
    _ = stAddRef(e.st);
    c.* = .{ .st = e.st, .at = e.at };
    out.* = c;
    return b.S_OK;
}

// A STORAGE'S STREAM: its entry's bytes in memory

const Stream = extern struct {
    vtbl: *const streams.StreamVtbl = &stream_vtbl,
    refs: u32 = 1,
    doc: *Doc,
    e: *Entry,
    pos: u64 = 0,

    fn of(p: *anyopaque) *Stream {
        return @ptrCast(@alignCast(p));
    }
};

const stream_vtbl: streams.StreamVtbl = .{
    .QueryInterface = smQuery,
    .AddRef = smAddRef,
    .Release = smRelease,
    .Read = smRead,
    .Write = smWrite,
    .Seek = smSeek,
    .SetSize = smSetSize,
    .CopyTo = streams.streamCopyTo,
    .Commit = smCommit,
    .Revert = smRevert,
    .LockRegion = smLock,
    .UnlockRegion = smLock,
    .Stat = smStat,
    .Clone = smClone,
};

fn newStream(doc: *Doc, e: *Entry) ?*Stream {
    const s = a.create(Stream) catch return null;
    _ = b.incr(&doc.refs);
    s.* = .{ .doc = doc, .e = e };
    return s;
}

fn smQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, b.IID_IStream) or b.eq(id, b.IID_ISequentialStream)) {
        _ = smAddRef(p);
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn smAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&Stream.of(p).refs);
}

fn smRelease(p: *anyopaque) callconv(cc) u32 {
    const s = Stream.of(p);
    const n = b.decr(&s.refs);
    if (n == 0) {
        s.doc.release();
        a.destroy(s);
    }
    return n;
}

fn smRead(p: *anyopaque, out: ?*anyopaque, n: u32, got: ?*u32) callconv(cc) HRESULT {
    const s = Stream.of(p);
    const dst: [*]u8 = @ptrCast(out orelse return STG_E_INVALIDPOINTER);
    const d = s.e.data.items;
    const k: usize = @intCast(@min(@as(u64, d.len) -| s.pos, n));
    if (k > 0) @memcpy(dst[0..k], d[@intCast(s.pos)..][0..k]);
    s.pos += k;
    if (got) |g| g.* = @intCast(k);
    return b.S_OK;
}

fn smWrite(p: *anyopaque, data: ?*const anyopaque, n: u32, put: ?*u32) callconv(cc) HRESULT {
    const s = Stream.of(p);
    if (put) |x| x.* = 0;
    if (!s.doc.writable) return STG_E_ACCESSDENIED;
    if (n == 0) return b.S_OK;
    const src: [*]const u8 = @ptrCast(data orelse return STG_E_INVALIDPOINTER);
    const end: usize = @intCast(s.pos + n);
    if (end > s.e.data.items.len) {
        const old = s.e.data.items.len;
        s.e.data.resize(a, end) catch return streams.STG_E_MEDIUMFULL;
        @memset(s.e.data.items[old..], 0);
    }
    @memcpy(s.e.data.items[@intCast(s.pos)..][0..n], src[0..n]);
    s.pos = end;
    s.doc.dirty = true;
    if (put) |x| x.* = n;
    return b.S_OK;
}

fn smSeek(p: *anyopaque, move: i64, origin: u32, out: ?*u64) callconv(cc) HRESULT {
    const s = Stream.of(p);
    const base: i64 = switch (origin) {
        0 => 0,
        1 => @intCast(s.pos),
        2 => @intCast(s.e.data.items.len),
        else => return STG_E_INVALIDFUNCTION,
    };
    const at = base + move;
    if (at < 0) return b.hr(0x80030019);
    s.pos = @intCast(at);
    if (out) |o| o.* = s.pos;
    return b.S_OK;
}

fn smSetSize(p: *anyopaque, n: u64) callconv(cc) HRESULT {
    const s = Stream.of(p);
    if (!s.doc.writable) return STG_E_ACCESSDENIED;
    const old = s.e.data.items.len;
    s.e.data.resize(a, @intCast(n)) catch return streams.STG_E_MEDIUMFULL;
    if (n > old) @memset(s.e.data.items[old..], 0);
    s.doc.dirty = true;
    return b.S_OK;
}

fn smCommit(_: *anyopaque, _: u32) callconv(cc) HRESULT {
    return b.S_OK;
}

fn smRevert(_: *anyopaque) callconv(cc) HRESULT {
    return b.S_OK;
}

fn smLock(_: *anyopaque, _: u64, _: u64, _: u32) callconv(cc) HRESULT {
    return STG_E_INVALIDFUNCTION;
}

fn smStat(p: *anyopaque, st: *STATSTG, flag: u32) callconv(cc) HRESULT {
    statOf(Stream.of(p).e, st, flag, 0);
    return b.S_OK;
}

fn smClone(p: *anyopaque, out: *?*anyopaque) callconv(cc) HRESULT {
    const s = Stream.of(p);
    const c = newStream(s.doc, s.e) orelse return b.E_OUTOFMEMORY;
    c.pos = s.pos;
    out.* = c;
    return b.S_OK;
}

// OPENING AND CREATING

fn rootEntry() ?*Entry {
    return newEntry(5, std.unicode.utf8ToUtf16LeStringLiteral("Root Entry"));
}

fn wrap(lb: *anyopaque, root: *Entry, mode: u32, dirty: bool, out: *?*anyopaque) HRESULT {
    const d = a.create(Doc) catch {
        root.destroy();
        return b.E_OUTOFMEMORY;
    };
    _ = b.addRef(lb);
    d.* = .{ .bytes = lb, .root = root, .writable = mode & (STGM_WRITE | STGM_READWRITE) != 0, .dirty = dirty };
    const s = newStorage(d, root, mode) orelse {
        d.release();
        return b.E_OUTOFMEMORY;
    };
    d.release(); // the storage holds it
    out.* = s;
    return b.S_OK;
}

pub fn StgCreateDocfileOnILockBytes(lb: ?*anyopaque, mode: u32, _: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return STG_E_INVALIDPOINTER;
    o.* = null;
    const l = lb orelse return STG_E_INVALIDPOINTER;
    const root = rootEntry() orelse return b.E_OUTOFMEMORY;
    return wrap(l, root, mode | STGM_READWRITE, true, o);
}

pub fn StgOpenStorageOnILockBytes(lb: ?*anyopaque, _: ?*anyopaque, mode: u32, _: ?*anyopaque, _: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return STG_E_INVALIDPOINTER;
    o.* = null;
    const l = lb orelse return STG_E_INVALIDPOINTER;
    var root: *Entry = undefined;
    const r = load(l, &root);
    if (r != b.S_OK) return r;
    return wrap(l, root, mode, false, o);
}

var temp_count: u32 = 0;

pub fn StgCreateDocfile(name: ?[*:0]const u16, mode: u32, _: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return STG_E_INVALIDPOINTER;
    o.* = null;
    var tmp: [64:0]u16 = undefined;
    const path: [*:0]const u16 = name orelse blk: {
        // no name, a temporary file, gone on release:
        temp_count += 1;
        var nb: [64]u8 = undefined;
        var db: [8]u8 = undefined;
        const d = zdos.getVar("SYSTEMDRIVE", &db) orelse "C:";
        const t = std.fmt.bufPrint(&nb, "{c}:\\TEMP\\~DF{d}.TMP", .{ if (d.len > 0) d[0] else 'C', temp_count }) catch return b.E_FAIL;
        const n = zdos.win32.toWide(t, tmp[0..63]);
        tmp[n] = 0;
        break :blk &tmp;
    };
    if (mode & STGM_CREATE == 0 and name != null) {
        if (b.K()) |k| if (k.GetFileAttributesW(path) != 0xFFFFFFFF) return STG_E_FILEALREADYEXISTS;
    }
    var lb: ?*anyopaque = null;
    const r = streams.fileBytes(path, true, true, &lb);
    if (r != b.S_OK) return r;
    defer _ = b.release(lb.?);
    const root = rootEntry() orelse return b.E_OUTOFMEMORY;
    return wrap(lb.?, root, mode | STGM_READWRITE, true, o);
}

pub fn StgOpenStorage(name: ?[*:0]const u16, _: ?*anyopaque, mode: u32, _: ?*anyopaque, _: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return STG_E_INVALIDPOINTER;
    o.* = null;
    const n = name orelse return STG_E_INVALIDNAME;
    var lb: ?*anyopaque = null;
    var r = streams.fileBytes(n, false, mode & (STGM_WRITE | STGM_READWRITE) != 0, &lb);
    if (r != b.S_OK) return if (r == b.hr(0x80070002) or r == b.hr(0x80070003)) STG_E_FILENOTFOUND else r;
    defer _ = b.release(lb.?);
    var root: *Entry = undefined;
    r = load(lb.?, &root);
    if (r != b.S_OK) return r;
    return wrap(lb.?, root, mode, false, o);
}

pub fn StgIsStorageFile(name: ?[*:0]const u16) callconv(cc) HRESULT {
    const n = name orelse return STG_E_INVALIDNAME;
    var lb: ?*anyopaque = null;
    const r = streams.fileBytes(n, false, false, &lb);
    if (r != b.S_OK) return STG_E_FILENOTFOUND;
    defer _ = b.release(lb.?);
    return StgIsStorageILockBytes(lb);
}

pub fn StgIsStorageILockBytes(lb: ?*anyopaque) callconv(cc) HRESULT {
    const l = lb orelse return STG_E_INVALIDPOINTER;
    const rd = b.method(*const fn (*anyopaque, u64, ?*anyopaque, u32, ?*u32) callconv(cc) HRESULT, l, 3);
    var sig: [8]u8 = undefined;
    var got: u32 = 0;
    if (rd(l, 0, &sig, 8, &got) < 0 or got < 8) return b.S_FALSE;
    return if (std.mem.eql(u8, &sig, &signature)) b.S_OK else b.S_FALSE;
}

// CLASSES AND FORMATS IN STORAGES

pub fn ReadClassStg(stg: ?*anyopaque, out: ?*GUID) callconv(cc) HRESULT {
    const s = stg orelse return STG_E_INVALIDPOINTER;
    const o = out orelse return STG_E_INVALIDPOINTER;
    var st: STATSTG = .{};
    const stat = b.method(*const fn (*anyopaque, *STATSTG, u32) callconv(cc) HRESULT, s, 17);
    const r = stat(s, &st, streams.STATFLAG_NONAME);
    if (r < 0) return r;
    o.* = st.clsid;
    return b.S_OK;
}

pub fn WriteClassStg(stg: ?*anyopaque, clsid: ?*const GUID) callconv(cc) HRESULT {
    const s = stg orelse return STG_E_INVALIDPOINTER;
    const set = b.method(*const fn (*anyopaque, ?*const GUID) callconv(cc) HRESULT, s, 15);
    return set(s, clsid);
}

const comp_obj = std.unicode.utf8ToUtf16LeStringLiteral("\x01CompObj");
const ole_stream = std.unicode.utf8ToUtf16LeStringLiteral("\x01Ole");

fn createStream(stg: *anyopaque, name: [*:0]const u16, out: *?*anyopaque) HRESULT {
    const create = b.method(*const fn (*anyopaque, ?[*:0]const u16, u32, u32, u32, ?*?*anyopaque) callconv(cc) HRESULT, stg, 3);
    return create(stg, name, STGM_CREATE | 0x10 | STGM_READWRITE, 0, 0, out);
}

fn openStream(stg: *anyopaque, name: [*:0]const u16, out: *?*anyopaque) HRESULT {
    const open = b.method(*const fn (*anyopaque, ?[*:0]const u16, ?*anyopaque, u32, u32, ?*?*anyopaque) callconv(cc) HRESULT, stg, 4);
    return open(stg, name, null, 0x10, 0, out);
}

fn writeAll(s: *anyopaque, bytes: []const u8) HRESULT {
    const wr = b.method(*const fn (*anyopaque, ?*const anyopaque, u32, ?*u32) callconv(cc) HRESULT, s, 4);
    var put: u32 = 0;
    return wr(s, bytes.ptr, @intCast(bytes.len), &put);
}

// The "\1CompObj" stream (MS-OLEDS 2.3.7): the header, the user type
// and clipboard format in ANSI, then in Unicode after the marker
pub fn WriteFmtUserTypeStg(stg: ?*anyopaque, cf: u32, user: ?[*:0]const u16) callconv(cc) HRESULT {
    const s = stg orelse return STG_E_INVALIDPOINTER;
    var clsid: GUID = std.mem.zeroes(GUID);
    _ = ReadClassStg(s, &clsid);
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(a);
    const w = buf.writer(a);
    const u = if (user) |p| std.mem.span(p) else &[_]u16{};
    var ab: [512]u8 = undefined;
    const ansi = zdos.win32.fromWide(u.ptr, @intCast(u.len), ab[0..511]);
    w.writeInt(u32, 0xFFFE0001, .little) catch return b.E_OUTOFMEMORY;
    w.writeInt(u32, 0x00000A03, .little) catch return b.E_OUTOFMEMORY;
    w.writeInt(u32, 0xFFFFFFFF, .little) catch return b.E_OUTOFMEMORY;
    w.writeAll(std.mem.asBytes(&clsid)) catch return b.E_OUTOFMEMORY;
    w.writeInt(u32, @intCast(ansi.len + 1), .little) catch return b.E_OUTOFMEMORY;
    w.writeAll(ansi) catch return b.E_OUTOFMEMORY;
    w.writeByte(0) catch return b.E_OUTOFMEMORY;
    // the format, none 0, a standard one -2 and its number:
    if (cf == 0) {
        w.writeInt(u32, 0, .little) catch return b.E_OUTOFMEMORY;
    } else {
        w.writeInt(u32, 0xFFFFFFFE, .little) catch return b.E_OUTOFMEMORY;
        w.writeInt(u32, cf, .little) catch return b.E_OUTOFMEMORY;
    }
    w.writeInt(u32, 0, .little) catch return b.E_OUTOFMEMORY; // Reserved1: no string
    w.writeInt(u32, 0x71B239F4, .little) catch return b.E_OUTOFMEMORY;
    w.writeInt(u32, @intCast(u.len + 1), .little) catch return b.E_OUTOFMEMORY;
    w.writeAll(std.mem.sliceAsBytes(u)) catch return b.E_OUTOFMEMORY;
    w.writeInt(u16, 0, .little) catch return b.E_OUTOFMEMORY;
    if (cf == 0) {
        w.writeInt(u32, 0, .little) catch return b.E_OUTOFMEMORY;
    } else {
        w.writeInt(u32, 0xFFFFFFFE, .little) catch return b.E_OUTOFMEMORY;
        w.writeInt(u32, cf, .little) catch return b.E_OUTOFMEMORY;
    }
    w.writeInt(u32, 0, .little) catch return b.E_OUTOFMEMORY;
    var st: ?*anyopaque = null;
    var r = createStream(s, comp_obj, &st);
    if (r < 0) return r;
    r = writeAll(st.?, buf.items);
    _ = b.release(st.?);
    return r;
}

pub fn ReadFmtUserTypeStg(stg: ?*anyopaque, cf_out: ?*u32, user_out: ?*?[*:0]u16) callconv(cc) HRESULT {
    const s = stg orelse return STG_E_INVALIDPOINTER;
    var st: ?*anyopaque = null;
    var r = openStream(s, comp_obj, &st);
    if (r < 0) return r;
    defer _ = b.release(st.?);
    var buf: [2048]u8 = undefined;
    const rd = b.method(*const fn (*anyopaque, ?*anyopaque, u32, ?*u32) callconv(cc) HRESULT, st.?, 3);
    var got: u32 = 0;
    r = rd(st.?, &buf, buf.len, &got);
    if (r < 0 or got < 32) return STG_E_DOCFILECORRUPT;
    const x = buf[0..got];
    var at: usize = 28;
    const alen = rd32(x, at);
    at += 4;
    if (alen > got or at + alen > got) return STG_E_DOCFILECORRUPT;
    const ansi = x[at .. at + (alen -| 1)];
    at += alen;
    var cf: u32 = 0;
    if (at + 4 > got) return STG_E_DOCFILECORRUPT;
    const tag = rd32(x, at);
    at += 4;
    if (tag == 0xFFFFFFFE or tag == 0xFFFFFFFF) {
        cf = rd32(x, at);
        at += 4;
    } else at += tag;
    if (cf_out) |o| o.* = cf;
    if (user_out) |o| {
        var wb: [512]u16 = undefined;
        const n = zdos.win32.toWide(ansi, &wb);
        o.* = b.dupWide(wb[0..n]);
    }
    return b.S_OK;
}

// The "\1Ole" stream's flags: bit 2, the object is to be converted
pub fn SetConvertStg(stg: ?*anyopaque, convert: i32) callconv(cc) HRESULT {
    const s = stg orelse return STG_E_INVALIDPOINTER;
    var st: ?*anyopaque = null;
    var bytes = [_]u8{0} ** 20;
    std.mem.writeInt(u32, bytes[0..4], 0x02000001, .little);
    if (openStream(s, ole_stream, &st) == b.S_OK) {
        const rd = b.method(*const fn (*anyopaque, ?*anyopaque, u32, ?*u32) callconv(cc) HRESULT, st.?, 3);
        var got: u32 = 0;
        _ = rd(st.?, &bytes, bytes.len, &got);
        _ = b.release(st.?);
    }
    var flags = std.mem.readInt(u32, bytes[4..8], .little);
    if (convert != 0) flags |= 4 else flags &= ~@as(u32, 4);
    std.mem.writeInt(u32, bytes[4..8], flags, .little);
    st = null;
    const r = createStream(s, ole_stream, &st);
    if (r < 0) return r;
    const w = writeAll(st.?, &bytes);
    _ = b.release(st.?);
    return w;
}

// A compound file's class; other files: no class known by name here
pub fn GetClassFile(name: ?[*:0]const u16, out: ?*GUID) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = std.mem.zeroes(GUID);
    if (StgIsStorageFile(name) == b.S_OK) {
        var stg: ?*anyopaque = null;
        const r = StgOpenStorage(name, null, 0x10, null, 0, &stg);
        if (r < 0) return r;
        defer _ = b.release(stg.?);
        return ReadClassStg(stg, o);
    }
    return MK_E_INVALIDEXTENSION;
}
