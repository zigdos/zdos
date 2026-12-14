// The cache (ftcache.h): faces, sizes, glyphs, and character codes kept
const std = @import("std");
const t = @import("types.zig");
const mem = @import("mem.zig");
const face = @import("face.zig");
const info = @import("info.zig");
const glyph = @import("glyph.zig");

const SKey = struct { id: usize, w: c_uint, h: c_uint, pixel: bool, xr: c_uint, yr: c_uint };
const Key = struct { cache: usize, s: SKey, flags: c_ulong, gindex: c_uint };
const FaceEnt = struct { id: t.FaceId, face: *t.FaceRec };
const SizeEnt = struct { key: SKey, size: *t.SizeRec };

pub const Node = struct {
    key: Key,
    prev: ?*Node = null,
    next: ?*Node = null,
    refs: usize = 0,
    dead: bool = false,
    bytes: usize = 0,
    glyph: ?*t.GlyphRec = null,
    sbit: t.SBitRec = .{},
};

pub const Cache = struct { mgr: *Manager, next: ?*Cache };

pub const Manager = struct {
    library: *anyopaque,
    memory: *t.Memory,
    a: std.mem.Allocator,
    max_faces: usize,
    max_sizes: usize,
    max_bytes: usize,
    requester: t.Requester,
    req_data: ?*anyopaque,
    faces: std.ArrayListUnmanaged(FaceEnt) = .{},
    sizes: std.ArrayListUnmanaged(SizeEnt) = .{},
    map: std.AutoHashMapUnmanaged(Key, *Node) = .{},
    // newest first:
    head: ?*Node = null,
    tail: ?*Node = null,
    bytes: usize = 0,
    caches: ?*Cache = null,
};

// NODES

fn unlink(m: *Manager, n: *Node) void {
    if (n.prev) |p| p.next = n.next else m.head = n.next;
    if (n.next) |x| x.prev = n.prev else m.tail = n.prev;
    n.prev = null;
    n.next = null;
}

fn pushFront(m: *Manager, n: *Node) void {
    n.prev = null;
    n.next = m.head;
    if (m.head) |h| h.prev = n else m.tail = n;
    m.head = n;
}

fn freeNode(m: *Manager, n: *Node) void {
    unlink(m, n);
    m.bytes -= n.bytes;
    if (n.glyph) |g| glyph.FT_Done_Glyph(g);
    mem.free(m.memory, n.sbit.buffer);
    mem.free(m.memory, n);
}

// Referenced nodes stay alive, unreachable, until their last unref:
fn drop(m: *Manager, n: *Node) void {
    if (n.dead) return;
    _ = m.map.remove(n.key);
    if (n.refs > 0) n.dead = true else freeNode(m, n);
}

fn evict(m: *Manager, keep: ?*Node) void {
    var it = m.tail;
    while (m.bytes > m.max_bytes) {
        const n = it orelse break;
        it = n.prev;
        if (n.refs == 0 and n != keep) drop(m, n);
    }
}

// FACES AND SIZES

fn faceIndex(m: *Manager, id: t.FaceId) ?usize {
    for (m.faces.items, 0..) |e, i| {
        if (e.id == id) return i;
    }
    return null;
}

fn dropFace(m: *Manager, id: t.FaceId) void {
    const k = @intFromPtr(id);
    var i: usize = 0;
    while (i < m.sizes.items.len) {
        if (m.sizes.items[i].key.id == k) {
            _ = face.FT_Done_Size(m.sizes.orderedRemove(i).size);
        } else i += 1;
    }
    var it = m.head;
    while (it) |n| {
        it = n.next;
        if (n.key.s.id == k) drop(m, n);
    }
    if (faceIndex(m, id)) |j| _ = face.FT_Done_Face(m.faces.orderedRemove(j).face);
}

fn reset(m: *Manager) void {
    var it = m.head;
    while (it) |n| {
        it = n.next;
        drop(m, n);
    }
    for (m.sizes.items) |s| _ = face.FT_Done_Size(s.size);
    m.sizes.clearRetainingCapacity();
    for (m.faces.items) |f| _ = face.FT_Done_Face(f.face);
    m.faces.clearRetainingCapacity();
}

fn lookupFace(m: *Manager, id: t.FaceId, out: **t.FaceRec) t.Err {
    if (faceIndex(m, id)) |i| {
        const e = m.faces.orderedRemove(i);
        m.faces.appendAssumeCapacity(e);
        out.* = e.face;
        return 0;
    }
    m.faces.ensureUnusedCapacity(m.a, 1) catch return t.err_out_of_memory;
    var f: ?*t.FaceRec = null;
    const e = m.requester(id, m.library, m.req_data, &f);
    if (e != 0) return e;
    const fr = f orelse return t.err_invalid_face;
    m.faces.appendAssumeCapacity(.{ .id = id, .face = fr });
    while (m.faces.items.len > m.max_faces) dropFace(m, m.faces.items[0].id);
    out.* = fr;
    return 0;
}

fn sizeKey(sc: *const t.Scaler) SKey {
    const px = sc.pixel != 0;
    return .{
        .id = @intFromPtr(sc.face_id),
        .w = sc.width,
        .h = sc.height,
        .pixel = px,
        .xr = if (px) 0 else sc.x_res,
        .yr = if (px) 0 else sc.y_res,
    };
}

fn lookupSize(m: *Manager, sc: *const t.Scaler, out: **t.SizeRec) t.Err {
    const k = sizeKey(sc);
    var f: *t.FaceRec = undefined;
    var e = lookupFace(m, sc.face_id, &f);
    if (e != 0) return e;
    for (m.sizes.items, 0..) |s, i| {
        if (std.meta.eql(s.key, k)) {
            _ = m.sizes.orderedRemove(i);
            m.sizes.appendAssumeCapacity(s);
            out.* = s.size;
            return face.FT_Activate_Size(s.size);
        }
    }
    m.sizes.ensureUnusedCapacity(m.a, 1) catch return t.err_out_of_memory;
    var sp: ?*t.SizeRec = null;
    e = face.FT_New_Size(f, &sp);
    if (e != 0) return e;
    const s = sp.?;
    e = face.FT_Activate_Size(s);
    const w: c_long = @bitCast(@as(c_ulong, sc.width));
    const h: c_long = @bitCast(@as(c_ulong, sc.height));
    if (e == 0) e = if (k.pixel)
        face.FT_Set_Pixel_Sizes(f, sc.width, sc.height)
    else
        face.FT_Set_Char_Size(f, w, h, sc.x_res, sc.y_res);
    if (e != 0) {
        _ = face.FT_Done_Size(s);
        return e;
    }
    m.sizes.appendAssumeCapacity(.{ .key = k, .size = s });
    while (m.sizes.items.len > m.max_sizes) _ = face.FT_Done_Size(m.sizes.orderedRemove(0).size);
    out.* = s;
    return 0;
}

// GLYPHS

const Kind = enum { image, sbit };

fn glyphBytes(g: *t.GlyphRec) usize {
    if (g.format == t.format_bitmap) {
        const b = &glyph.asBitmap(g).bitmap;
        return @sizeOf(t.BitmapGlyphRec) + @as(usize, @abs(b.pitch)) * b.rows;
    }
    const o: *t.OutlineGlyphRec = @ptrCast(@alignCast(g));
    return @sizeOf(t.OutlineGlyphRec) + @as(usize, o.outline.n_points) * (@sizeOf(t.Vector) + 1) +
        @as(usize, o.outline.n_contours) * 2;
}

// Too large for an SBitRec: left empty.
fn fillSBit(m: *Manager, n: *Node, s: *t.GlyphSlotRec) t.Err {
    if (s.format != t.format_bitmap) return t.err_invalid_glyph_format;
    const b = &s.bitmap;
    const cast = std.math.cast;
    n.sbit = .{
        .width = cast(u8, b.width) orelse return 0,
        .height = cast(u8, b.rows) orelse return 0,
        .left = cast(i8, s.bitmap_left) orelse return 0,
        .top = cast(i8, s.bitmap_top) orelse return 0,
        .format = b.pixel_mode,
        .max_grays = if (b.num_grays > 0) @intCast(@min(b.num_grays - 1, 255)) else 0,
        .pitch = cast(c_short, b.pitch) orelse return 0,
        .xadvance = cast(i8, (s.advance.x + 32) >> 6) orelse return 0,
        .yadvance = cast(i8, (s.advance.y + 32) >> 6) orelse return 0,
    };
    const len = @as(usize, @abs(b.pitch)) * b.rows;
    const src = b.buffer orelse return 0;
    if (len == 0) return 0;
    const buf = mem.alloc(m.memory, u8, len) orelse {
        n.sbit = .{};
        return t.err_out_of_memory;
    };
    @memcpy(buf, src[0..len]);
    n.sbit.buffer = buf.ptr;
    n.bytes = len;
    return 0;
}

fn lookup(c: *Cache, sc: *const t.Scaler, flags: c_ulong, gindex: c_uint, kind: Kind, anode: ?*?*Node) struct { t.Err, ?*Node } {
    const m = c.mgr;
    const key: Key = .{ .cache = @intFromPtr(c), .s = sizeKey(sc), .flags = flags, .gindex = gindex };
    const n = m.map.get(key) orelse blk: {
        var sz: *t.SizeRec = undefined;
        var e = lookupSize(m, sc, &sz);
        if (e != 0) return .{ e, null };
        const f = sz.face;
        var lf: i32 = @bitCast(@as(u32, @truncate(flags)));
        if (kind == .sbit) lf |= t.load_render;
        e = face.FT_Load_Glyph(f, gindex, lf);
        if (e != 0) return .{ e, null };
        const slot = f.glyph orelse return .{ t.err_invalid_slot, null };
        const n = mem.create(m.memory, Node) orelse return .{ t.err_out_of_memory, null };
        n.* = .{ .key = key };
        if (kind == .sbit) {
            e = fillSBit(m, n, slot);
        } else {
            e = glyph.FT_Get_Glyph(slot, &n.glyph);
            if (e == 0) n.bytes = glyphBytes(n.glyph.?);
        }
        if (e == 0) m.map.put(m.a, key, n) catch {
            e = t.err_out_of_memory;
        };
        if (e != 0) {
            if (n.glyph) |g| glyph.FT_Done_Glyph(g);
            mem.free(m.memory, n.sbit.buffer);
            mem.free(m.memory, n);
            return .{ e, null };
        }
        n.bytes += @sizeOf(Node);
        m.bytes += n.bytes;
        pushFront(m, n);
        evict(m, n);
        break :blk n;
    };
    unlink(m, n);
    pushFront(m, n);
    if (anode) |a| {
        n.refs += 1;
        a.* = n;
    }
    return .{ 0, n };
}

fn imageType(it: *const t.ImageType) t.Scaler {
    return .{ .face_id = it.face_id, .width = it.width, .height = it.height, .pixel = 1, .x_res = 0, .y_res = 0 };
}

fn typeFlags(it: *const t.ImageType) c_ulong {
    return @as(u32, @bitCast(it.flags));
}

// MANAGER

pub fn FTC_Manager_New(library: ?*anyopaque, max_faces: c_uint, max_sizes: c_uint, max_bytes: c_ulong, requester: ?t.Requester, req_data: ?*anyopaque, out: ?*?*Manager) callconv(.c) t.Err {
    const o = out orelse return t.err_invalid_argument;
    o.* = null;
    const lp = library orelse return t.err_invalid_library;
    const rq = requester orelse return t.err_invalid_argument;
    const memory = mem.lib(lp).memory;
    const m = mem.create(memory, Manager) orelse return t.err_out_of_memory;
    m.* = .{
        .library = lp,
        .memory = memory,
        .a = mem.allocator(memory),
        .max_faces = if (max_faces == 0) 2 else max_faces,
        .max_sizes = if (max_sizes == 0) 4 else max_sizes,
        .max_bytes = if (max_bytes == 0) 200000 else max_bytes,
        .requester = rq,
        .req_data = req_data,
    };
    o.* = m;
    return 0;
}

pub fn FTC_Manager_Reset(mp: ?*Manager) callconv(.c) void {
    reset(mp orelse return);
}

pub fn FTC_Manager_Done(mp: ?*Manager) callconv(.c) void {
    const m = mp orelse return;
    reset(m);
    while (m.head) |n| freeNode(m, n);
    m.map.deinit(m.a);
    m.sizes.deinit(m.a);
    m.faces.deinit(m.a);
    while (m.caches) |c| {
        m.caches = c.next;
        mem.free(m.memory, c);
    }
    mem.free(m.memory, m);
}

pub fn FTC_Manager_LookupFace(mp: ?*Manager, id: t.FaceId, aface: ?*?*t.FaceRec) callconv(.c) t.Err {
    const o = aface orelse return t.err_invalid_argument;
    o.* = null;
    var f: *t.FaceRec = undefined;
    const e = lookupFace(mp orelse return t.err_invalid_cache, id, &f);
    if (e == 0) o.* = f;
    return e;
}

pub fn FTC_Manager_LookupSize(mp: ?*Manager, scaler: ?*const t.Scaler, asize: ?*?*t.SizeRec) callconv(.c) t.Err {
    const o = asize orelse return t.err_invalid_argument;
    o.* = null;
    const m = mp orelse return t.err_invalid_cache;
    var s: *t.SizeRec = undefined;
    const e = lookupSize(m, scaler orelse return t.err_invalid_argument, &s);
    if (e == 0) o.* = s;
    return e;
}

pub fn FTC_Node_Unref(np: ?*Node, mp: ?*Manager) callconv(.c) void {
    const n = np orelse return;
    const m = mp orelse return;
    if (n.refs > 0) n.refs -= 1;
    if (n.refs == 0 and n.dead) freeNode(m, n) else evict(m, null);
}

pub fn FTC_Manager_RemoveFaceID(mp: ?*Manager, id: t.FaceId) callconv(.c) void {
    dropFace(mp orelse return, id);
}

fn newCache(mp: ?*Manager, out: ?*?*Cache) t.Err {
    const o = out orelse return t.err_invalid_argument;
    o.* = null;
    const m = mp orelse return t.err_invalid_cache;
    const c = mem.create(m.memory, Cache) orelse return t.err_out_of_memory;
    c.* = .{ .mgr = m, .next = m.caches };
    m.caches = c;
    o.* = c;
    return 0;
}

// CHARACTER CODES

pub fn FTC_CMapCache_New(mp: ?*Manager, out: ?*?*Cache) callconv(.c) t.Err {
    return newCache(mp, out);
}

pub fn FTC_CMapCache_Lookup(cp: ?*Cache, id: t.FaceId, cmap_index: c_int, code: u32) callconv(.c) c_uint {
    const c = cp orelse return 0;
    var f: *t.FaceRec = undefined;
    if (lookupFace(c.mgr, id, &f) != 0) return 0;
    if (cmap_index < 0) return face.FT_Get_Char_Index(f, code);
    if (cmap_index >= f.num_charmaps) return 0;
    const maps = f.charmaps orelse return 0;
    const old = f.charmap;
    if (info.FT_Set_Charmap(f, maps[@intCast(cmap_index)]) != 0) return 0;
    const g = face.FT_Get_Char_Index(f, code);
    f.charmap = old;
    return g;
}

// IMAGES

pub fn FTC_ImageCache_New(mp: ?*Manager, out: ?*?*Cache) callconv(.c) t.Err {
    return newCache(mp, out);
}

pub fn FTC_ImageCache_LookupScaler(cp: ?*Cache, scaler: ?*const t.Scaler, load_flags: c_ulong, gindex: c_uint, aglyph: ?*?*t.GlyphRec, anode: ?*?*Node) callconv(.c) t.Err {
    if (anode) |a| a.* = null;
    const c = cp orelse return t.err_invalid_cache;
    const o = aglyph orelse return t.err_invalid_argument;
    o.* = null;
    const e, const n = lookup(c, scaler orelse return t.err_invalid_argument, load_flags, gindex, .image, anode);
    if (n) |x| o.* = x.glyph;
    return e;
}

pub fn FTC_ImageCache_Lookup(cp: ?*Cache, it: ?*const t.ImageType, gindex: c_uint, aglyph: ?*?*t.GlyphRec, anode: ?*?*Node) callconv(.c) t.Err {
    const ty = it orelse return t.err_invalid_argument;
    const sc = imageType(ty);
    return FTC_ImageCache_LookupScaler(cp, &sc, typeFlags(ty), gindex, aglyph, anode);
}

// SMALL BITMAPS

pub fn FTC_SBitCache_New(mp: ?*Manager, out: ?*?*Cache) callconv(.c) t.Err {
    return newCache(mp, out);
}

pub fn FTC_SBitCache_LookupScaler(cp: ?*Cache, scaler: ?*const t.Scaler, load_flags: c_ulong, gindex: c_uint, sbit: ?*?*t.SBitRec, anode: ?*?*Node) callconv(.c) t.Err {
    if (anode) |a| a.* = null;
    const c = cp orelse return t.err_invalid_cache;
    const o = sbit orelse return t.err_invalid_argument;
    o.* = null;
    const e, const n = lookup(c, scaler orelse return t.err_invalid_argument, load_flags, gindex, .sbit, anode);
    if (n) |x| o.* = &x.sbit;
    return e;
}

pub fn FTC_SBitCache_Lookup(cp: ?*Cache, it: ?*const t.ImageType, gindex: c_uint, sbit: ?*?*t.SBitRec, anode: ?*?*Node) callconv(.c) t.Err {
    const ty = it orelse return t.err_invalid_argument;
    const sc = imageType(ty);
    return FTC_SBitCache_LookupScaler(cp, &sc, typeFlags(ty), gindex, sbit, anode);
}
