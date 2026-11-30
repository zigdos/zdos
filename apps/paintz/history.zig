// UNDO AND REDO ON DISK: a journal of records (the tiles of a step
// before and after it, layers added, deleted, moved or changed), only
// the steps' places kept in memory. It starts with the picture's
// layers, so after a crash it can be replayed into the picture as it
// was at its last step.
const std = @import("std");
const image = @import("image.zig");
const Doc = image.Doc;
const Layer = image.Layer;
const Tile = image.Tile;

// Where the records go: a file in the program, memory in the tests
pub const Store = struct {
    ctx: *anyopaque,
    // at the end; false: written not all (disk full)
    append: *const fn (ctx: *anyopaque, data: []const u8) bool,
    read_at: *const fn (ctx: *anyopaque, at: u64, buf: []u8) bool,
    size: *const fn (ctx: *anyopaque) u64,
};

const magic = "ZPJ1";

const Kind = enum(u8) {
    base_layer = 1, // a layer of the picture at the start: its snapshot
    tile_before = 2,
    tile_after = 3,
    layer_add = 4, // index, the layer's snapshot
    layer_del = 5, // index, the layer's snapshot
    layer_move = 6, // from, to
    layer_props = 7, // id, the properties before and after
    step_end = 8, // the step's name
    size = 9, // width, height (the picture's first record)
    resize = 10, // the size before and after (its layers out)
    step_drop = 11, // the open step's records not to be replayed
};

// A layer's properties, as they're kept and changed by a step
pub const Props = extern struct {
    name: [64]u8 = undefined,
    name_len: u8 = 0,
    visible: bool = true,
    opacity: u8 = 255,
    blend: u8 = 0,
    has_text: bool = false,
    text: image.Text = .{},
    fx: image.Effects = .{},

    pub fn of(l: *const Layer) Props {
        var p: Props = .{ .name_len = @intCast(l.name_len), .visible = l.visible, .opacity = l.opacity, .blend = @intFromEnum(l.blend), .has_text = l.text != null, .fx = l.fx };
        @memcpy(p.name[0..l.name_len], l.name_buf[0..l.name_len]);
        if (l.text) |t| p.text = t;
        return p;
    }

    pub fn apply(p: Props, l: *Layer) void {
        l.setName(p.name[0..p.name_len]);
        l.visible = p.visible;
        l.opacity = p.opacity;
        l.blend = std.meta.intToEnum(image.Blend, p.blend) catch .normal;
        l.text = if (p.has_text) p.text else null;
        l.fx = p.fx;
    }
};

const Key = struct { id: u32, tx: u16, ty: u16 };

const Step = struct {
    start: u64,
    end: u64,
    label: [32]u8 = undefined,
    label_len: u8 = 0,

    pub fn name(s: *const Step) []const u8 {
        return s.label[0..s.label_len];
    }
};

pub const History = struct {
    alloc: std.mem.Allocator,
    store: Store,
    ok: bool = true, // false: the store failed; no more undo
    steps: std.ArrayListUnmanaged(Step) = .empty,
    done: usize = 0, // steps applied (undo takes steps[done - 1])
    // the step being made:
    open: bool = false,
    open_start: u64 = 0,
    open_label: [32]u8 = undefined,
    open_label_len: u8 = 0,
    touched: std.AutoArrayHashMapUnmanaged(Key, void) = .empty,

    pub fn init(alloc: std.mem.Allocator, store: Store, doc: *const Doc) History {
        var h: History = .{ .alloc = alloc, .store = store };
        var b: [16]u8 = undefined;
        @memcpy(b[0..4], magic);
        std.mem.writeInt(u32, b[4..8], 0, .little);
        h.put(b[0..8]);
        var sz: [8]u8 = undefined;
        std.mem.writeInt(u32, sz[0..4], @intCast(doc.width), .little);
        std.mem.writeInt(u32, sz[4..8], @intCast(doc.height), .little);
        h.record(.size, &sz);
        for (doc.layers.items, 0..) |l, i| h.snapshot(.base_layer, doc, l, @intCast(i));
        return h;
    }

    pub fn deinit(h: *History) void {
        h.steps.deinit(h.alloc);
        h.touched.deinit(h.alloc);
    }

    pub fn canUndo(h: *const History) bool {
        return h.ok and h.done > 0 and !h.open;
    }

    pub fn canRedo(h: *const History) bool {
        return h.ok and h.done < h.steps.items.len and !h.open;
    }

    pub fn undoName(h: *const History) []const u8 {
        return if (h.done > 0) h.steps.items[h.done - 1].name() else "";
    }

    pub fn redoName(h: *const History) []const u8 {
        return if (h.done < h.steps.items.len) h.steps.items[h.done].name() else "";
    }

    // WRITING

    fn put(h: *History, data: []const u8) void {
        if (!h.ok) return;
        if (!h.store.append(h.store.ctx, data)) h.ok = false;
    }

    fn record(h: *History, kind: Kind, payload: []const u8) void {
        var head: [5]u8 = undefined;
        head[0] = @intFromEnum(kind);
        std.mem.writeInt(u32, head[1..5], @intCast(payload.len), .little);
        h.put(&head);
        h.put(payload);
    }

    // Records made of parts: their length first
    fn recordParts(h: *History, kind: Kind, parts: []const []const u8) void {
        var n: usize = 0;
        for (parts) |p| n += p.len;
        var head: [5]u8 = undefined;
        head[0] = @intFromEnum(kind);
        std.mem.writeInt(u32, head[1..5], @intCast(n), .little);
        h.put(&head);
        for (parts) |p| h.put(p);
    }

    pub fn begin(h: *History, label: []const u8) void {
        if (h.open) h.commit(null);
        h.open = true;
        h.open_start = h.store.size(h.store.ctx);
        h.open_label_len = @intCast(@min(label.len, h.open_label.len));
        @memcpy(h.open_label[0..h.open_label_len], label[0..h.open_label_len]);
        h.touched.clearRetainingCapacity();
    }

    // Before a tile of l changes in the open step: what it was (once)
    pub fn before(h: *History, doc: *const Doc, l: *const Layer, tx: i32, ty: i32) void {
        if (!h.open or !h.ok) return;
        const key: Key = .{ .id = l.id, .tx = @intCast(tx), .ty = @intCast(ty) };
        const gop = h.touched.getOrPut(h.alloc, key) catch {
            h.ok = false;
            return;
        };
        if (gop.found_existing) return;
        h.tileRecord(.tile_before, key, l.tiles[doc.tileIndex(tx, ty)]);
    }

    fn tileRecord(h: *History, kind: Kind, key: Key, t: ?*const Tile) void {
        var head: [8]u8 = undefined;
        std.mem.writeInt(u32, head[0..4], key.id, .little);
        std.mem.writeInt(u16, head[4..6], key.tx, .little);
        std.mem.writeInt(u16, head[6..8], key.ty, .little);
        var enc: [image.tile_px * 6 + 1]u8 = undefined;
        const body = encodeTile(t, &enc);
        h.recordParts(kind, &.{ &head, body });
    }

    pub fn layerAdded(h: *History, doc: *const Doc, index: usize) void {
        if (!h.open) return;
        h.snapshot(.layer_add, doc, doc.layers.items[index], @intCast(index));
    }

    // Before l (at index) is taken out of the list
    pub fn layerDeleted(h: *History, doc: *const Doc, index: usize) void {
        if (!h.open) return;
        h.snapshot(.layer_del, doc, doc.layers.items[index], @intCast(index));
    }

    pub fn layerMoved(h: *History, from: usize, to: usize) void {
        if (!h.open) return;
        var b: [8]u8 = undefined;
        std.mem.writeInt(u32, b[0..4], @intCast(from), .little);
        std.mem.writeInt(u32, b[4..8], @intCast(to), .little);
        h.record(.layer_move, &b);
    }

    // The picture's new size: after its layers' layerDeleted, before
    // their layerAdded at the new size
    pub fn resized(h: *History, was_w: i32, was_h: i32, now_w: i32, now_h: i32) void {
        if (!h.open) return;
        var b: [16]u8 = undefined;
        for ([_]i32{ was_w, was_h, now_w, now_h }, 0..) |v, i| std.mem.writeInt(u32, b[i * 4 ..][0..4], @intCast(v), .little);
        h.record(.resize, &b);
    }

    pub fn propsChanged(h: *History, id: u32, was: Props, now: Props) void {
        if (!h.open) return;
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, id, .little);
        h.recordParts(.layer_props, &.{ &b, std.mem.asBytes(&was), std.mem.asBytes(&now) });
    }

    fn snapshot(h: *History, kind: Kind, doc: *const Doc, l: *const Layer, index: u32) void {
        var head: [12]u8 = undefined;
        std.mem.writeInt(u32, head[0..4], index, .little);
        std.mem.writeInt(u32, head[4..8], l.id, .little);
        var n: u32 = 0;
        for (l.tiles) |t| if (t != null) {
            n += 1;
        };
        std.mem.writeInt(u32, head[8..12], n, .little);
        const props = Props.of(l);
        // the record's tiles: each its place and its encoding:
        var len: usize = head.len + @sizeOf(Props);
        var enc: [image.tile_px * 6 + 1]u8 = undefined;
        for (l.tiles) |t| if (t) |p| {
            len += 4 + 4 + encodeTile(p, &enc).len;
        };
        var rh: [5]u8 = undefined;
        rh[0] = @intFromEnum(kind);
        std.mem.writeInt(u32, rh[1..5], @intCast(len), .little);
        h.put(&rh);
        h.put(&head);
        h.put(std.mem.asBytes(&props));
        for (l.tiles, 0..) |t, i| if (t) |p| {
            const body = encodeTile(p, &enc);
            var th: [8]u8 = undefined;
            std.mem.writeInt(u16, th[0..2], @intCast(@as(i32, @intCast(i)) - @divFloor(@as(i32, @intCast(i)), doc.tw) * doc.tw), .little);
            std.mem.writeInt(u16, th[2..4], @intCast(@divFloor(@as(i32, @intCast(i)), doc.tw)), .little);
            std.mem.writeInt(u32, th[4..8], @intCast(body.len), .little);
            h.put(&th);
            h.put(body);
        };
    }

    // The step done: the tiles it touched as they are now, its end;
    // the steps undone before it gone
    pub fn commit(h: *History, doc: ?*const Doc) void {
        if (!h.open) return;
        h.open = false;
        if (doc) |d| for (h.touched.keys()) |k| {
            const l = d.byId(k.id) orelse continue;
            h.tileRecord(.tile_after, k, l.tiles[d.tileIndex(k.tx, k.ty)]);
        };
        h.record(.step_end, h.open_label[0..h.open_label_len]);
        if (!h.ok) return;
        h.steps.shrinkRetainingCapacity(h.done);
        var s: Step = .{ .start = h.open_start, .end = h.store.size(h.store.ctx), .label_len = h.open_label_len };
        @memcpy(s.label[0..s.label_len], h.open_label[0..s.label_len]);
        h.steps.append(h.alloc, s) catch {
            h.ok = false;
            return;
        };
        h.done = h.steps.items.len;
    }

    // The open step thrown away: its tiles back as they were
    pub fn cancel(h: *History, doc: *Doc) void {
        if (!h.open) return;
        h.open = false;
        const end = h.store.size(h.store.ctx);
        h.replay(doc, h.open_start, end, false) catch {};
        h.record(.step_drop, "");
    }

    // The open step forgotten, the picture left as it is
    pub fn discard(h: *History) void {
        if (!h.open) return;
        h.open = false;
        h.record(.step_drop, "");
    }

    // READING

    pub fn undo(h: *History, doc: *Doc) bool {
        if (!h.canUndo()) return false;
        const s = h.steps.items[h.done - 1];
        h.replay(doc, s.start, s.end, false) catch {
            h.ok = false;
            return false;
        };
        h.done -= 1;
        return true;
    }

    pub fn redo(h: *History, doc: *Doc) bool {
        if (!h.canRedo()) return false;
        const s = h.steps.items[h.done];
        h.replay(doc, s.start, s.end, true) catch {
            h.ok = false;
            return false;
        };
        h.done += 1;
        return true;
    }

    // A step's records applied forward (redo) or backward (undo)
    fn replay(h: *History, doc: *Doc, start: u64, end: u64, forward: bool) !void {
        // their places first, then in order or the other way:
        var places: std.ArrayListUnmanaged(u64) = .empty;
        defer places.deinit(h.alloc);
        var at = start;
        while (at < end) {
            var head: [5]u8 = undefined;
            if (!h.store.read_at(h.store.ctx, at, &head)) return error.Read;
            try places.append(h.alloc, at);
            at += 5 + std.mem.readInt(u32, head[1..5], .little);
        }
        var i: usize = 0;
        while (i < places.items.len) : (i += 1) {
            const p = places.items[if (forward) i else places.items.len - 1 - i];
            try applyRecord(h.alloc, h.store, doc, p, forward);
        }
    }
};

const max_record = image.tile_px * 6 + 64;

fn readRecord(alloc: std.mem.Allocator, store: Store, at: u64) !struct { kind: Kind, data: []u8 } {
    var head: [5]u8 = undefined;
    if (!store.read_at(store.ctx, at, &head)) return error.Read;
    const kind = std.meta.intToEnum(Kind, head[0]) catch return error.BadRecord;
    const len = std.mem.readInt(u32, head[1..5], .little);
    const data = try alloc.alloc(u8, len);
    errdefer alloc.free(data);
    if (!store.read_at(store.ctx, at + 5, data)) return error.Read;
    return .{ .kind = kind, .data = data };
}

fn applyRecord(alloc: std.mem.Allocator, store: Store, doc: *Doc, at: u64, forward: bool) !void {
    const r = try readRecord(alloc, store, at);
    defer alloc.free(r.data);
    const d = r.data;
    switch (r.kind) {
        .tile_before, .tile_after => {
            // undo takes the befores, redo the afters:
            if ((r.kind == .tile_after) != forward) return;
            const l = doc.byId(std.mem.readInt(u32, d[0..4], .little)) orelse return;
            const tx: i32 = std.mem.readInt(u16, d[4..6], .little);
            const ty: i32 = std.mem.readInt(u16, d[6..8], .little);
            try setTile(doc, l, tx, ty, d[8..]);
            l.fx_dirty = true;
            doc.dirtyTile(tx, ty);
        },
        .layer_add, .layer_del => {
            const index = std.mem.readInt(u32, d[0..4], .little);
            const add = (r.kind == .layer_add) == forward;
            if (add) {
                const l = try layerFrom(doc, d);
                try doc.insertLayer(@min(index, doc.layers.items.len), l);
            } else {
                const id = std.mem.readInt(u32, d[4..8], .little);
                const i = doc.indexOf(id) orelse return;
                const l = doc.layers.orderedRemove(i);
                doc.freeLayer(l);
                if (doc.current >= doc.layers.items.len and doc.current > 0) doc.current -= 1;
                doc.dirtyAll();
            }
        },
        .layer_move => {
            const from = std.mem.readInt(u32, d[0..4], .little);
            const to = std.mem.readInt(u32, d[4..8], .little);
            const a, const b = if (forward) .{ from, to } else .{ to, from };
            if (a >= doc.layers.items.len or b >= doc.layers.items.len) return;
            const l = doc.layers.orderedRemove(a);
            try doc.layers.insert(doc.alloc, b, l);
            doc.dirtyAll();
        },
        .layer_props => {
            const l = doc.byId(std.mem.readInt(u32, d[0..4], .little)) orelse return;
            var p: Props = undefined;
            const n: usize = @sizeOf(Props);
            @memcpy(std.mem.asBytes(&p), d[4 + (if (forward) n else @as(usize, 0)) ..][0..n]);
            p.apply(l);
            doc.layerChanged(l);
        },
        .resize => {
            const k: usize = if (forward) 8 else 0;
            const w: i32 = @intCast(std.mem.readInt(u32, d[k..][0..4], .little));
            const hh: i32 = @intCast(std.mem.readInt(u32, d[k + 4 ..][0..4], .little));
            try doc.setSize(w, hh);
            doc.dirtyAll();
        },
        .base_layer, .step_end, .size, .step_drop => {},
    }
}

// A layer from its snapshot (layer_add, layer_del, base_layer)
fn layerFrom(doc: *Doc, d: []const u8) !*Layer {
    const id = std.mem.readInt(u32, d[4..8], .little);
    const n = std.mem.readInt(u32, d[8..12], .little);
    var p: Props = undefined;
    @memcpy(std.mem.asBytes(&p), d[12..][0..@sizeOf(Props)]);
    const l = try doc.newLayer("");
    errdefer doc.freeLayer(l);
    l.id = id;
    if (id >= doc.next_id) doc.next_id = id + 1;
    p.apply(l);
    var at: usize = 12 + @sizeOf(Props);
    var k: u32 = 0;
    while (k < n) : (k += 1) {
        if (at + 8 > d.len) return error.BadRecord;
        const tx: i32 = std.mem.readInt(u16, d[at..][0..2], .little);
        const ty: i32 = std.mem.readInt(u16, d[at + 2 ..][0..2], .little);
        const len = std.mem.readInt(u32, d[at + 4 ..][0..4], .little);
        at += 8;
        if (at + len > d.len or tx >= doc.tw or ty >= doc.th) return error.BadRecord;
        try setTile(doc, l, tx, ty, d[at .. at + len]);
        at += len;
    }
    return l;
}

fn setTile(doc: *Doc, l: *Layer, tx: i32, ty: i32, enc: []const u8) !void {
    if (tx >= doc.tw or ty >= doc.th) return error.BadRecord;
    const i = doc.tileIndex(tx, ty);
    if (enc.len == 0 or enc[0] == 0) {
        if (l.tiles[i]) |t| doc.alloc.destroy(t);
        l.tiles[i] = null;
        return;
    }
    const t = try doc.tileOf(l, tx, ty);
    try decodeTile(enc, t);
}

// TILES IN THE JOURNAL: 0 none, 1 raw, 2 runs (count, value)
pub fn encodeTile(t: ?*const Tile, out: []u8) []const u8 {
    const p = t orelse {
        out[0] = 0;
        return out[0..1];
    };
    var n: usize = 1;
    var i: usize = 0;
    while (i < p.len) {
        var run: usize = 1;
        while (i + run < p.len and p[i + run] == p[i] and run < 65535) run += 1;
        if (n + 6 > 1 + image.tile_px * 4) break;
        std.mem.writeInt(u16, out[n..][0..2], @intCast(run), .little);
        std.mem.writeInt(u32, out[n + 2 ..][0..4], p[i], .little);
        n += 6;
        i += run;
    }
    if (i == p.len) {
        out[0] = 2;
        return out[0..n];
    }
    out[0] = 1;
    for (p, 0..) |v, k| std.mem.writeInt(u32, out[1 + k * 4 ..][0..4], v, .little);
    return out[0 .. 1 + image.tile_px * 4];
}

pub fn decodeTile(enc: []const u8, t: *Tile) !void {
    switch (enc[0]) {
        1 => {
            if (enc.len < 1 + image.tile_px * 4) return error.BadRecord;
            for (t, 0..) |*v, k| v.* = std.mem.readInt(u32, enc[1 + k * 4 ..][0..4], .little);
        },
        2 => {
            var at: usize = 1;
            var i: usize = 0;
            while (at + 6 <= enc.len) : (at += 6) {
                const run = std.mem.readInt(u16, enc[at..][0..2], .little);
                const v = std.mem.readInt(u32, enc[at + 2 ..][0..4], .little);
                if (i + run > t.len) return error.BadRecord;
                @memset(t[i .. i + run], v);
                i += run;
            }
            if (i != t.len) return error.BadRecord;
        },
        else => return error.BadRecord,
    }
}

// RECOVERY: the picture made again from a journal left behind, as
// it was after its last whole step
pub fn recover(alloc: std.mem.Allocator, store: Store) !*Doc {
    const total = store.size(store.ctx);
    var head: [8]u8 = undefined;
    if (total < 8 or !store.read_at(store.ctx, 0, &head) or !std.mem.eql(u8, head[0..4], magic)) return error.NotJournal;
    var at: u64 = 8;
    var doc: ?*Doc = null;
    errdefer if (doc) |d| d.deinit();
    // the steps' records, applied once a step's end is there:
    var pending: std.ArrayListUnmanaged(u64) = .empty;
    defer pending.deinit(alloc);
    while (at + 5 <= total) {
        var rh: [5]u8 = undefined;
        if (!store.read_at(store.ctx, at, &rh)) break;
        const len = std.mem.readInt(u32, rh[1..5], .little);
        if (at + 5 + len > total) break;
        const kind = std.meta.intToEnum(Kind, rh[0]) catch break;
        switch (kind) {
            .size => {
                const r = try readRecord(alloc, store, at);
                defer alloc.free(r.data);
                doc = try Doc.init(alloc, @intCast(std.mem.readInt(u32, r.data[0..4], .little)), @intCast(std.mem.readInt(u32, r.data[4..8], .little)));
            },
            .base_layer => {
                const d = doc orelse return error.NotJournal;
                const r = try readRecord(alloc, store, at);
                defer alloc.free(r.data);
                const l = try layerFrom(d, r.data);
                try d.insertLayer(d.layers.items.len, l);
            },
            .step_end => {
                const d = doc orelse return error.NotJournal;
                for (pending.items) |p| try applyRecord(alloc, store, d, p, true);
                pending.clearRetainingCapacity();
            },
            .step_drop => pending.clearRetainingCapacity(),
            else => try pending.append(alloc, at),
        }
        at += 5 + len;
    }
    const d = doc orelse return error.NotJournal;
    doc = null;
    for (d.layers.items) |l| l.fx_dirty = true;
    d.current = if (d.layers.items.len > 0) d.layers.items.len - 1 else 0;
    return d;
}

// TESTS: a store in memory

const MemStore = struct {
    buf: std.ArrayListUnmanaged(u8) = .empty,
    alloc: std.mem.Allocator,

    fn store(m: *MemStore) Store {
        return .{ .ctx = m, .append = append, .read_at = readAt, .size = size };
    }
    fn append(ctx: *anyopaque, data: []const u8) bool {
        const m: *MemStore = @ptrCast(@alignCast(ctx));
        m.buf.appendSlice(m.alloc, data) catch return false;
        return true;
    }
    fn readAt(ctx: *anyopaque, at: u64, out: []u8) bool {
        const m: *MemStore = @ptrCast(@alignCast(ctx));
        if (at + out.len > m.buf.items.len) return false;
        @memcpy(out, m.buf.items[@intCast(at)..][0..out.len]);
        return true;
    }
    fn size(ctx: *anyopaque) u64 {
        const m: *MemStore = @ptrCast(@alignCast(ctx));
        return m.buf.items.len;
    }
};

test "tile encoding round trip" {
    var t: Tile = undefined;
    for (&t, 0..) |*v, i| v.* = if (i < 1000) 0xFF0000FF else @intCast(i);
    var enc: [image.tile_px * 6 + 1]u8 = undefined;
    const e = encodeTile(&t, &enc);
    var back: Tile = undefined;
    try decodeTile(e, &back);
    try std.testing.expectEqualSlices(u32, &t, &back);
    @memset(&t, 0x80123456);
    try std.testing.expect(encodeTile(&t, &enc).len < 100);
}

test "undo, redo, layers, recovery" {
    const a = std.testing.allocator;
    var mem: MemStore = .{ .alloc = a };
    defer mem.buf.deinit(a);
    const d = try Doc.init(a, 130, 70);
    defer d.deinit();
    const bg = try d.newLayer("Background");
    try d.insertLayer(0, bg);
    (try d.tileOf(bg, 0, 0))[5] = 0xFFFFFFFF;
    var h = History.init(a, mem.store(), d);
    defer h.deinit();
    // a stroke on two tiles:
    h.begin("Brush");
    h.before(d, bg, 0, 0);
    (try d.tileOf(bg, 0, 0))[5] = 0xFF00FF00;
    h.before(d, bg, 2, 1);
    (try d.tileOf(bg, 2, 1))[1] = 0xFFFF0000;
    h.commit(d);
    // a layer added and renamed:
    h.begin("New layer");
    const l2 = try d.newLayer("Layer 2");
    try d.insertLayer(1, l2);
    h.layerAdded(d, 1);
    h.commit(d);
    h.begin("Rename");
    const was = Props.of(l2);
    l2.setName("Top");
    h.propsChanged(l2.id, was, Props.of(l2));
    h.commit(d);
    try std.testing.expect(h.undo(d));
    try std.testing.expectEqualStrings("Layer 2", d.layers.items[1].name());
    try std.testing.expect(h.undo(d));
    try std.testing.expectEqual(@as(usize, 1), d.layers.items.len);
    try std.testing.expect(h.undo(d));
    try std.testing.expectEqual(@as(u32, 0xFFFFFFFF), d.get(bg, 5, 0));
    try std.testing.expect(bg.tiles[d.tileIndex(2, 1)] == null);
    try std.testing.expect(h.redo(d));
    try std.testing.expectEqual(@as(u32, 0xFF00FF00), d.get(bg, 5, 0));
    try std.testing.expect(h.redo(d) and h.redo(d));
    try std.testing.expectEqualStrings("Top", d.layers.items[1].name());
    // what a crash would leave, made again:
    const r = try recover(a, mem.store());
    defer r.deinit();
    try std.testing.expectEqual(@as(usize, 2), r.layers.items.len);
    try std.testing.expectEqual(@as(u32, 0xFFFF0000), r.get(r.layers.items[0], 129, 64));
    try std.testing.expectEqualStrings("Top", r.layers.items[1].name());
}

test "a turned picture undone, redone, recovered; a cancelled step not" {
    const transform = @import("transform.zig");
    const a = std.testing.allocator;
    var mem: MemStore = .{ .alloc = a };
    defer mem.buf.deinit(a);
    const d = try Doc.init(a, 100, 40);
    defer d.deinit();
    const bg = try d.newLayer("Background");
    try d.insertLayer(0, bg);
    (try d.tileOf(bg, 0, 0))[0] = 0xFF112233;
    var h = History.init(a, mem.store(), d);
    defer h.deinit();
    const Keep = struct {
        fn change(_: *image.Text) bool {
            return true;
        }
        fn retext(_: *Doc, _: *Layer) void {}
    };
    try transform.picture(a, d, &h, "Turn", 40, 100, transform.turnMap(.right, 100, 40), Keep.change, Keep.retext);
    try std.testing.expectEqual(@as(u32, 0xFF112233), d.get(d.layers.items[0], 39, 0));
    try std.testing.expect(h.undo(d));
    try std.testing.expectEqual(@as(i32, 100), d.width);
    try std.testing.expectEqual(@as(usize, 1), d.layers.items.len);
    try std.testing.expectEqual(@as(u32, 0xFF112233), d.get(d.layers.items[0], 0, 0));
    try std.testing.expect(h.redo(d));
    try std.testing.expectEqual(@as(i32, 40), d.width);
    // a step thrown away, then one kept:
    const top = d.layers.items[0];
    h.begin("Brush");
    h.before(d, top, 0, 1);
    (try d.tileOf(top, 0, 1))[0] = 0xFFFFFFFF;
    h.cancel(d);
    h.begin("Rename");
    const was = Props.of(top);
    top.setName("B");
    h.propsChanged(top.id, was, Props.of(top));
    h.commit(d);
    const r = try recover(a, mem.store());
    defer r.deinit();
    try std.testing.expectEqual(@as(i32, 40), r.width);
    try std.testing.expectEqual(@as(usize, 1), r.layers.items.len);
    try std.testing.expectEqual(@as(u32, 0xFF112233), r.get(r.layers.items[0], 39, 0));
    try std.testing.expectEqual(@as(u32, 0), r.get(r.layers.items[0], 0, 64));
    try std.testing.expectEqualStrings("B", r.layers.items[0].name());
}
