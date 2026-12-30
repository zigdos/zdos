// 3D through virglrenderer: gpu.Draw as its command stream. State
// objects are made once and kept by their content; vertices,
// texels, and commands go through a ring the host copies from.
// Callers hold the driver lock.
const std = @import("std");
const drv = @import("drv");
const gpu = drv.gpu;
const ring = @import("ring.zig");
const tgsi = @import("tgsi.zig");
const fixed = @import("../common/gpu/fixed.zig");

const Header = ring.Header;

pub const max_clients = 16;
const max_objects = 16384;
const segment_bytes = 1 << 20;
const segments = 4;
const staging_bytes = segments * segment_bytes;
const command_words = 16384;
const command_buffers = 8;
const cache_size = 1024;

const Object = struct {
    kind: enum(u8) { free, buffer, texture, program } = .free,
    client: u8 = 0,
    res: u32 = 0, // program: the vertex shader
    fragment: u32 = 0,
    size: usize = 0,
    batch: u32 = 0, // the last that used it
    info: gpu.TextureInfo = undefined,
    vertex_constants: u32 = 0,
    fragment_constants: u32 = 0,
};

const Kind = enum(u8) { none, blend, rasterizer, dsa, shader, elements, view, sampler, surface };

const Cached = struct { hash: u64 = 0, handle: u32 = 0, res: u32 = 0, kind: Kind = .none };

const Client = struct {
    used: bool = false,
    context: u32 = 0,
    stream: u32 = 0, // host copy of the staging ring
    staging: [*]align(4096) u8 = undefined,
    at: usize = 0,
    serials: [segments]u32 = @splat(0),
    dirty: [2]usize = .{ 0, 0 }, // staging the stream lacks
    commands: [*]align(4096) u32 = undefined,
    command_serials: [command_buffers]u32 = @splat(0),
    buffer: usize = 0,
    words: usize = 0,
    batch: u32 = 1,
    last: u32 = 0, // serial of the last submission
    next_handle: u32 = 1,
    cache: [cache_size]Cached = @splat(.{}),
    bound: [16]u32 = @splat(0), // objects by Kind
    solid: u32 = 0, // the program of clear
    fixed_keys: [64]fixed.Key = undefined,
    fixed_programs: [64]u32 = @splat(0),
    fixed_next: usize = 0,
    made: fixed.Made = .{},
    text: [32768]u8 = undefined,
};

var objects: [*]Object = undefined;
var ready = false;
var clients: [max_clients]?*Client = @splat(null);
var next_res: u32 = 16;
var next_context: u32 = 1;
var next_object: u32 = 1;
var view_targets = false;
pub var max_size: u32 = 4096;
pub var renderer: [64]u8 = @splat(0);
pub var screen_res: u32 = 0;

fn pagesOf(bytes: usize) usize {
    return (bytes + 4095) / 4096;
}

// CAPABILITIES

const CapsetInfo = extern struct { header: Header, index: u32, pad: u32 = 0 };
const CapsetInfoAnswer = extern struct { header: Header, id: u32, version: u32, size: u32, pad: u32 };
const GetCapset = extern struct { header: Header, id: u32, version: u32 };

pub fn start(capsets: u32) bool {
    const page = ring.api.alloc_pages(2) orelse return false;
    defer ring.api.free_pages(page, 2);
    var id: u32 = 0;
    var version: u32 = 0;
    var size: u32 = 0;
    for (0..@min(capsets, 8)) |i| {
        const len = @sizeOf(CapsetInfoAnswer);
        if (!ring.ask(&CapsetInfo{ .header = .{ .kind = 0x108 }, .index = @intCast(i) }, null, page[0..len])) continue;
        const a: *const CapsetInfoAnswer = @ptrCast(page);
        if (a.id != 1 and a.id != 2 or a.id < id) continue;
        id = a.id;
        version = a.version;
        size = a.size;
    }
    if (id == 0) return false;
    const len = @min(size + @sizeOf(Header), 8192);
    if (!ring.ask(&GetCapset{ .header = .{ .kind = 0x109 }, .id = id, .version = version }, null, page[0..len])) return false;
    if (id == 2 and size >= 190 * 4) {
        const w = std.mem.bytesAsSlice(u32, page[@sizeOf(Header)..][0 .. 190 * 4]);
        view_targets = w[98] & 2 != 0;
        if (w[121] >= 2048) max_size = @min(w[121], 16384);
        @memcpy(&renderer, std.mem.sliceAsBytes(w[174..190]));
    }
    const p = ring.api.alloc_pages(pagesOf(max_objects * @sizeOf(Object))) orelse return false;
    objects = @ptrCast(@alignCast(p));
    for (objects[0..max_objects]) |*o| o.* = .{};
    ready = true;
    return true;
}

// CLIENTS

const CreateContext = extern struct { header: Header, name_len: u32 = 4, init: u32 = 0, name: [64]u8 = "ZDOS".* ++ @as([60]u8, @splat(0)) };
const ContextResource = extern struct { header: Header, res: u32, pad: u32 = 0 };

pub fn open() u32 {
    const slot = for (&clients, 0..) |c, i| {
        if (c == null) break i;
    } else return 0;
    const api = ring.api;
    const own = api.alloc_pages(pagesOf(@sizeOf(Client))) orelse return 0;
    const c: *Client = @ptrCast(@alignCast(own));
    c.* = .{};
    c.staging = api.alloc_pages(pagesOf(staging_bytes)) orelse {
        api.free_pages(own, pagesOf(@sizeOf(Client)));
        return 0;
    };
    c.commands = @ptrCast(api.alloc_pages(pagesOf(command_words * 4 * command_buffers)) orelse {
        api.free_pages(c.staging, pagesOf(staging_bytes));
        api.free_pages(own, pagesOf(@sizeOf(Client)));
        return 0;
    });
    c.context = next_context;
    next_context += 1;
    clients[slot] = c;
    _ = ring.send(&CreateContext{ .header = .{ .kind = 0x200, .context = c.context } }, null, null);
    c.stream = resource(c, 0, 64, 0x10, staging_bytes, 1, 1, 1, 0);
    if (screen_res != 0) attach(c, screen_res);
    return @intCast(slot + 1);
}

pub fn close(id: u32) void {
    const c = clientOf(id) orelse return;
    submit(c, false);
    _ = finish(c);
    for (objects[1..max_objects], 1..) |*o, i| {
        if (o.kind != .free and o.client == id) free(@intCast(i));
    }
    unref(c.stream);
    _ = ring.ask(&Header{ .kind = 0x201, .context = c.context }, null, null);
    clients[id - 1] = null;
    ring.api.free_pages(@ptrCast(c.commands), pagesOf(command_words * 4 * command_buffers));
    ring.api.free_pages(c.staging, pagesOf(staging_bytes));
    ring.api.free_pages(@ptrCast(@alignCast(c)), pagesOf(@sizeOf(Client)));
}

fn clientOf(id: u32) ?*Client {
    return if (id == 0 or id > max_clients) null else clients[id - 1];
}

pub fn attach(c: *Client, res: u32) void {
    _ = ring.send(&ContextResource{ .header = .{ .kind = 0x202, .context = c.context }, .res = res }, null, null);
}

pub fn attachScreen() void {
    for (&clients) |c| if (c) |x| attach(x, screen_res);
}

// RESOURCES

const Create3d = extern struct {
    header: Header,
    res: u32,
    target: u32,
    format: u32,
    bind: u32,
    width: u32,
    height: u32,
    depth: u32,
    layers: u32,
    last_level: u32,
    samples: u32 = 0,
    flags: u32 = 0,
    pad: u32 = 0,
};
const Backing = extern struct { header: Header, res: u32, count: u32 = 1, address: u64, len: u32, pad: u32 = 0 };

fn resource(c: *Client, target: u32, format: u32, uses: u32, w: u32, h: u32, d: u32, layers: u32, last_level: u32) u32 {
    const res = next_res;
    next_res += 1;
    const s = ring.send(&Create3d{
        .header = .{ .kind = 0x204, .context = c.context },
        .res = res,
        .target = target,
        .format = format,
        .bind = uses,
        .width = w,
        .height = h,
        .depth = d,
        .layers = layers,
        .last_level = last_level,
    }, null, null);
    if (s == 0) return 0;
    _ = ring.send(&Backing{ .header = .{ .kind = 0x106 }, .res = res, .address = @intFromPtr(c.staging), .len = staging_bytes }, null, null);
    attach(c, res);
    return res;
}

fn unref(res: u32) void {
    _ = ring.send(&ContextResource{ .header = .{ .kind = 0x102 }, .res = res }, null, null);
}

fn newObject() ?struct { o: *Object, id: u32 } {
    for (0..max_objects - 1) |_| {
        const i = next_object;
        next_object = if (i + 1 == max_objects) 1 else i + 1;
        if (objects[i].kind == .free) return .{ .o = &objects[i], .id = i };
    }
    return null;
}

fn objectOf(id: u32) ?*Object {
    if (!ready or id == 0 or id >= max_objects or objects[id].kind == .free) return null;
    return &objects[id];
}

pub fn buffer(client: u32, size: usize) u32 {
    const c = clientOf(client) orelse return 0;
    if (size == 0 or size > 1 << 30) return 0;
    const n = newObject() orelse return 0;
    const res = resource(c, 0, 64, 0x10, @intCast(size), 1, 1, 1, 0);
    if (res == 0) return 0;
    n.o.* = .{ .kind = .buffer, .client = @intCast(client), .res = res, .size = size };
    return n.id;
}

pub fn formatOf(f: gpu.Format) u32 {
    return switch (f) {
        .bgra8 => 1,
        .bgrx8 => 2,
        .rgba8 => 67,
        .b5g6r5 => 7,
        .bgr5a1 => 5,
        .bgra4 => 6,
        .r8 => 64,
        .rg8 => 65,
        .rgba16f => 94,
        .rgba32f => 31,
        .dxt1 => 106,
        .dxt3 => 107,
        .dxt5 => 108,
        .d16 => 16,
        .d24s8 => 20, // depth in the high bits: textureMove turns it
        else => 0,
    };
}

fn shapeOf(s: gpu.Shape) u32 {
    return switch (s) {
        .cube => 4,
        .volume => 3,
        else => 2,
    };
}

pub fn texture(client: u32, d: *const gpu.TextureInfo) u32 {
    const c = clientOf(client) orelse return 0;
    const format = formatOf(d.format);
    if (format == 0 or d.width == 0 or d.height == 0 or d.levels == 0) return 0;
    if (d.width > max_size or d.height > max_size or d.levels > 15) return 0;
    const n = newObject() orelse return 0;
    var uses: u32 = 8; // sampled
    if (d.format.isDepth()) uses |= 1 else if (d.target != 0) uses |= 2;
    const depth = if (d.shape == .volume) @max(d.depth, 1) else 1;
    const res = resource(c, shapeOf(d.shape), format, uses, d.width, d.height, depth, if (d.shape == .cube) 6 else 1, d.levels - 1);
    if (res == 0) return 0;
    n.o.* = .{ .kind = .texture, .client = @intCast(client), .res = res, .info = d.* };
    return n.id;
}

pub fn free(id: u32) void {
    const o = objectOf(id) orelse return;
    const c = clientOf(o.client) orelse return;
    if (o.kind == .program) {
        destroy(c, .shader, o.res);
        destroy(c, .shader, o.fragment);
        o.* = .{};
        return;
    }
    for (&c.cache) |*e| {
        if (e.res != o.res or e.kind == .none) continue;
        destroy(c, e.kind, e.handle);
        e.* = .{};
    }
    submit(c, false);
    unref(o.res);
    o.* = .{};
}

// TRANSFERS

const Transfer = extern struct {
    header: Header,
    box: [6]u32,
    offset: u64,
    res: u32,
    level: u32 = 0,
    stride: u32 = 0,
    layer_stride: u32 = 0,
};

// len bytes of the staging ring that the host no longer reads
fn stage(c: *Client, len: usize, alignment: usize) ?usize {
    if (len > segment_bytes) return null;
    var at = std.mem.alignForward(usize, c.at, alignment);
    const segment = c.at / segment_bytes;
    if (at + len > (segment + 1) * segment_bytes or at / segment_bytes != segment) {
        sendStream(c);
        // What was staged is read once the commands so far are:
        submit(c, false);
        c.serials[segment] = ring.send(&ContextResource{ .header = .{ .kind = 0x202, .context = c.context }, .res = c.stream }, null, null);
        const next = (segment + 1) % segments;
        if (!ring.wait(c.serials[next])) return null;
        at = next * segment_bytes;
    }
    c.at = at + len;
    // the end belongs to the segment it closes:
    if (c.at % segment_bytes == 0) c.at -= 1;
    return at;
}

fn sendStream(c: *Client) void {
    const from = c.dirty[0];
    const to = c.dirty[1];
    if (to <= from) return;
    c.dirty = .{ 0, 0 };
    _ = ring.send(&Transfer{
        .header = .{ .kind = 0x205, .context = c.context },
        .box = .{ @intCast(from), 0, 0, @intCast(to - from), 1, 1 },
        .offset = from,
        .res = c.stream,
    }, null, null);
}

// data into the stream buffer: its offset there
fn stream(c: *Client, data: []const u8, alignment: usize) ?usize {
    const at = stage(c, data.len, alignment) orelse return null;
    @memcpy(c.staging[at..][0..data.len], data);
    if (c.dirty[1] == 0 or at < c.dirty[0]) c.dirty = .{ at, at + data.len } else c.dirty[1] = at + data.len;
    return at;
}

// Commands that use o go first
fn settle(c: *Client, o: *const Object) void {
    if (o.batch == c.batch) submit(c, false);
}

pub fn bufferWrite(id: u32, at: usize, data: []const u8) bool {
    const o = objectOf(id) orelse return false;
    const c = clientOf(o.client) orelse return false;
    if (o.kind != .buffer or at > o.size or data.len > o.size - at) return false;
    settle(c, o);
    var i: usize = 0;
    while (i < data.len) {
        const n = @min(data.len - i, segment_bytes / 2);
        const from = stage(c, n, 16) orelse return false;
        @memcpy(c.staging[from..][0..n], data[i..][0..n]);
        if (ring.send(&Transfer{
            .header = .{ .kind = 0x205, .context = c.context },
            .box = .{ @intCast(at + i), 0, 0, @intCast(n), 1, 1 },
            .offset = from,
            .res = o.res,
        }, null, null) == 0) return false;
        i += n;
    }
    return true;
}

fn copyRow(f: gpu.Format, to: []u8, from: []const u8, turn: u5) void {
    if (f != .d24s8) return @memcpy(to, from);
    for (std.mem.bytesAsSlice(u32, to), std.mem.bytesAsSlice(u32, from)) |*x, v| x.* = std.math.rotl(u32, v, @as(u32, turn));
}

pub fn textureMove(id: u32, box: *const gpu.Box, data: [*]u8, pitch: usize, reading: bool) bool {
    const o = objectOf(id) orelse return false;
    const c = clientOf(o.client) orelse return false;
    if (o.kind != .texture or box.level >= o.info.levels) return false;
    if (box.w == 0 or box.h == 0 or box.d == 0) return true;
    const lw = @max(o.info.width >> @intCast(box.level), 1);
    const lh = @max(o.info.height >> @intCast(box.level), 1);
    if (box.x > lw or box.w > lw - box.x or box.y > lh or box.h > lh - box.y) return false;
    if (reading) submit(c, false) else settle(c, o);
    const f = o.info.format;
    const unit: u32 = if (f.blocks()) 4 else 1;
    const row = @as(usize, (box.w + unit - 1) / unit) * f.bytes();
    const rows = (box.h + unit - 1) / unit;
    const most: u32 = @intCast(@max(@min(segment_bytes / 2 / row, rows), 1));
    for (0..box.d) |z| {
        var y: u32 = 0;
        while (y < rows) {
            const n = @min(rows - y, most);
            const at = stage(c, row * n, 64) orelse return false;
            const user = data + (z * rows + y) * pitch;
            if (!reading) for (0..n) |i| copyRow(f, c.staging[at + i * row ..][0..row], user[i * pitch ..][0..row], 8);
            const s = ring.send(&Transfer{
                .header = .{ .kind = if (reading) 0x206 else 0x205, .context = c.context },
                .box = .{ box.x, box.y + y * unit, box.z + @as(u32, @intCast(z)), box.w, @min(n * unit, box.h - y * unit), 1 },
                .offset = at,
                .res = o.res,
                .level = box.level,
                .stride = @intCast(row),
                .layer_stride = @intCast(row * n),
            }, null, null);
            if (s == 0) return false;
            if (reading) {
                if (!ring.wait(s)) return false;
                for (0..n) |i| copyRow(f, user[i * pitch ..][0..row], c.staging[at + i * row ..][0..row], 24);
            }
            y += n;
        }
    }
    return true;
}

// COMMANDS

const Submit = extern struct { header: Header, size: u32, pad: u32 = 0 };

pub fn submit(c: *Client, fence: bool) void {
    sendStream(c);
    if (c.words == 0 and !fence) return;
    const base = c.commands + c.buffer * command_words;
    if (c.words == 0) {
        base[0] = 0; // a NOP
        c.words = 1;
    }
    const s = ring.send(&Submit{
        .header = .{ .kind = 0x207, .flags = if (fence) ring.flag_fence else 0, .fence = c.batch, .context = c.context },
        .size = @intCast(c.words * 4),
    }, std.mem.sliceAsBytes(base[0..c.words]), null);
    c.command_serials[c.buffer] = s;
    c.last = s;
    c.words = 0;
    c.batch +%= 1;
    c.buffer = (c.buffer + 1) % command_buffers;
    _ = ring.wait(c.command_serials[c.buffer]);
}

fn finish(c: *Client) bool {
    submit(c, true);
    return ring.wait(c.last);
}

pub fn finishAll() bool {
    var ok = true;
    for (&clients) |c| if (c) |x| {
        ok = finish(x) and ok;
    };
    return ok;
}

pub fn flushAll() void {
    for (&clients) |c| if (c) |x| submit(x, false);
}

fn room(c: *Client, words: usize) void {
    if (c.words + words > command_words) submit(c, false);
}

fn word(c: *Client, v: u32) void {
    c.commands[c.buffer * command_words + c.words] = v;
    c.words += 1;
}

fn float(c: *Client, v: f32) void {
    word(c, @bitCast(v));
}

// Room for the whole command is made by the caller
fn command(c: *Client, op: u32, kind: u32, words: []const u32) void {
    word(c, op | kind << 8 | @as(u32, @intCast(words.len)) << 16);
    @memcpy((c.commands + c.buffer * command_words + c.words)[0..words.len], words);
    c.words += words.len;
}

const Cmd = struct {
    const create = 1;
    const bind = 2;
    const destroy = 3;
    const viewport = 4;
    const framebuffer = 5;
    const vertex_buffers = 6;
    const clear = 7;
    const draw = 8;
    const views = 10;
    const index_buffer = 11;
    const constants = 12;
    const stencil_ref = 13;
    const blend_color = 14;
    const scissor = 15;
    const blit = 16;
    const copy = 17;
    const samplers = 18;
    const bind_shader = 31;
};

fn typeOf(k: Kind) u32 {
    return switch (k) {
        .blend => 1,
        .rasterizer => 2,
        .dsa => 3,
        .shader => 4,
        .elements => 5,
        .view => 6,
        .sampler => 7,
        .surface => 8,
        .none => 0,
    };
}

fn destroy(c: *Client, k: Kind, handle: u32) void {
    if (handle == 0) return;
    room(c, 2);
    command(c, Cmd.destroy, typeOf(k), &.{handle});
    for (&c.bound) |*b| if (b.* == handle) {
        b.* = 0;
    };
}

fn newHandle(c: *Client) u32 {
    c.next_handle += 1;
    return c.next_handle;
}

// The object of these words (all after its handle), made once
fn object(c: *Client, k: Kind, res: u32, words: []const u32) u32 {
    const hash = std.hash.Wyhash.hash(@intFromEnum(k), std.mem.sliceAsBytes(words));
    const first: usize = @intCast(hash % cache_size);
    var victim = &c.cache[first];
    for (0..8) |i| {
        const e = &c.cache[(first + i) % cache_size];
        if (e.kind == k and e.hash == hash) return e.handle;
        if (e.kind == .none and victim.kind != .none) victim = e;
    }
    if (victim.kind != .none) destroy(c, victim.kind, victim.handle);
    room(c, words.len + 2);
    const handle = newHandle(c);
    word(c, Cmd.create | typeOf(k) << 8 | @as(u32, @intCast(words.len + 1)) << 16);
    word(c, handle);
    for (words) |w| word(c, w);
    victim.* = .{ .hash = hash, .handle = handle, .res = res, .kind = k };
    return handle;
}

fn bind(c: *Client, k: Kind, handle: u32) void {
    const b = &c.bound[@intFromEnum(k)];
    if (b.* == handle) return;
    b.* = handle;
    room(c, 2);
    command(c, Cmd.bind, typeOf(k), &.{handle});
}

// PROGRAMS

fn shader(c: *Client, s: *const gpu.Shader, vertex: bool) u32 {
    const text = tgsi.text(s, vertex, &c.text) orelse return 0;
    const words = (text.len + 3) / 4;
    room(c, words + 6);
    if (words + 6 > command_words) return 0;
    const handle = newHandle(c);
    word(c, Cmd.create | 4 << 8 | @as(u32, @intCast(words + 5)) << 16);
    word(c, handle);
    word(c, @intFromBool(!vertex));
    word(c, @intCast(text.len));
    word(c, s.count * 20 + 1024);
    word(c, 0);
    const to: [*]u8 = @ptrCast(c.commands + c.buffer * command_words + c.words);
    @memset(to[0 .. words * 4], 0);
    @memcpy(to[0..text.len], text);
    c.words += words;
    return handle;
}

pub fn program(client: u32, vertex: *const gpu.Shader, fragment: *const gpu.Shader) u32 {
    const c = clientOf(client) orelse return 0;
    const n = newObject() orelse return 0;
    const v = shader(c, vertex, true);
    const f = shader(c, fragment, false);
    if (v == 0 or f == 0) {
        destroy(c, .shader, v);
        destroy(c, .shader, f);
        return 0;
    }
    n.o.* = .{ .kind = .program, .client = @intCast(client), .res = v, .fragment = f, .vertex_constants = vertex.constants, .fragment_constants = fragment.constants };
    return n.id;
}

fn fixedProgram(c: *Client, client: u32, f: *const gpu.Fixed) u32 {
    const key = fixed.keyOf(f);
    for (&c.fixed_keys, &c.fixed_programs) |*k, p| {
        if (p != 0 and std.mem.eql(u8, std.mem.asBytes(k), std.mem.asBytes(&key))) return p;
    }
    fixed.make(&c.made, f);
    const p = program(client, &c.made.vertex, &c.made.fragment);
    if (p == 0) return 0;
    const i = c.fixed_next;
    c.fixed_next = (i + 1) % c.fixed_programs.len;
    if (c.fixed_programs[i] != 0) free(c.fixed_programs[i]);
    c.fixed_keys[i] = key;
    c.fixed_programs[i] = p;
    return p;
}

// DRAWING

fn surface(c: *Client, t: *const gpu.Target) ?u32 {
    if (t.texture == 0) return 0;
    const o = objectOf(t.texture) orelse return null;
    if (o.kind != .texture) return null;
    o.batch = c.batch;
    return object(c, .surface, o.res, &.{ o.res, formatOf(o.info.format), t.level, t.layer | t.layer << 16 });
}

fn setTargets(c: *Client, targets: *const [gpu.max_targets]gpu.Target, depth: *const gpu.Target) bool {
    var words: [2 + gpu.max_targets]u32 = undefined;
    words[1] = surface(c, depth) orelse return false;
    var n: usize = 0;
    for (targets, 0..) |*t, i| {
        words[2 + i] = surface(c, t) orelse return false;
        if (words[2 + i] != 0) n = i + 1;
    }
    words[0] = @intCast(n);
    room(c, 8);
    command(c, Cmd.framebuffer, 0, words[0 .. 2 + n]);
    return true;
}

fn factor(f: gpu.Blend) u32 {
    return switch (f) {
        .zero => 0x11,
        .one => 1,
        .src_color => 2,
        .inv_src_color => 0x12,
        .src_alpha => 3,
        .inv_src_alpha => 0x13,
        .dst_alpha => 4,
        .inv_dst_alpha => 0x14,
        .dst_color => 5,
        .inv_dst_color => 0x15,
        .src_alpha_saturate => 6,
        .constant => 7,
        .inv_constant => 0x17,
        .constant_alpha => 8,
        .inv_constant_alpha => 0x18,
        else => 1,
    };
}

fn stencilOp(s: gpu.StencilOp) u32 {
    return switch (s) {
        .keep => 0,
        .zero => 1,
        .replace => 2,
        .increment => 3,
        .decrement => 4,
        .increment_wrap => 5,
        .decrement_wrap => 6,
        .invert => 7,
        else => 0,
    };
}

fn stencilWord(s: *const gpu.Stencil) u32 {
    return 1 | @intFromEnum(s.func) << 1 | stencilOp(s.fail) << 4 | stencilOp(s.pass) << 7 |
        stencilOp(s.depth_fail) << 10 | (s.mask & 0xFF) << 13 | (s.write & 0xFF) << 21;
}

fn wrapOf(w: gpu.Wrap) u32 {
    return switch (w) {
        .clamp => 2,
        .border => 3,
        .mirror => 4,
        else => 0,
    };
}

fn vertexFormat(f: gpu.VertexFormat) u32 {
    return switch (f) {
        .float1 => 28,
        .float2 => 29,
        .float3 => 30,
        .ubyte4_norm => 67,
        .bgra8_norm => 1,
        .ubyte4 => 72,
        .short2 => 61,
        .short4 => 63,
        .short2_norm => 57,
        .short4_norm => 59,
        .ushort2_norm => 49,
        .ushort4_norm => 51,
        .byte4_norm => 77,
        .half2 => 92,
        .half4 => 94,
        else => 31,
    };
}

fn setTextures(c: *Client, bound: []const gpu.Bound, stage_of: u32) bool {
    var count: usize = 0;
    for (bound, 0..) |b, i| if (b.texture != 0) {
        count = i + 1;
    };
    var views: [2 + gpu.max_textures]u32 = undefined;
    var samplers: [2 + gpu.max_textures]u32 = undefined;
    views[0] = stage_of;
    views[1] = 0;
    samplers[0] = stage_of;
    samplers[1] = 0;
    for (bound[0..count], 0..) |*b, i| {
        views[2 + i] = 0;
        samplers[2 + i] = 0;
        if (b.texture == 0) continue;
        const o = objectOf(b.texture) orelse return false;
        if (o.kind != .texture) return false;
        o.batch = c.batch;
        const s = &b.sampler;
        const target: u32 = if (view_targets) shapeOf(o.info.shape) << 24 else 0;
        const layers: u32 = if (o.info.shape == .cube) 5 << 16 else 0;
        const swizzle: u32 = switch (o.info.format) {
            .bgrx8 => 0 | 1 << 3 | 2 << 6 | 5 << 9,
            else => 0 | 1 << 3 | 2 << 6 | 3 << 9,
        };
        views[2 + i] = object(c, .view, o.res, &.{ o.res, formatOf(o.info.format) | target, layers, (o.info.levels - 1) << 8, swizzle });
        const mip: u32 = switch (s.mip) {
            .nearest => 0,
            .linear => 1,
            else => 2,
        };
        samplers[2 + i] = object(c, .sampler, 0, &.{
            wrapOf(s.wrap[0]) | wrapOf(s.wrap[1]) << 3 | wrapOf(s.wrap[2]) << 6 |
                @as(u32, @intFromBool(s.min == .linear)) << 9 | mip << 11 |
                @as(u32, @intFromBool(s.mag == .linear)) << 13 | 1 << 19 |
                @as(u32, if (s.aniso > 1) @min(s.aniso, 16) else 0) << 20,
            @bitCast(s.bias),
            @bitCast(s.min_lod),
            @bitCast(s.max_lod),
            @bitCast(s.border[0]),
            @bitCast(s.border[1]),
            @bitCast(s.border[2]),
            @bitCast(s.border[3]),
        });
    }
    if (count == 0) return true;
    room(c, 2 * (3 + count));
    command(c, Cmd.views, 0, views[0 .. 2 + count]);
    command(c, Cmd.samplers, 0, samplers[0 .. 2 + count]);
    return true;
}

fn setConstants(c: *Client, stage_of: u32, values: []const [4]f32) void {
    const n = values.len * 4;
    room(c, n + 3);
    word(c, Cmd.constants | @as(u32, @intCast(n + 2)) << 16);
    word(c, stage_of);
    word(c, 0);
    const to = c.commands + c.buffer * command_words + c.words;
    @memcpy(to[0..n], std.mem.bytesAsSlice(u32, std.mem.sliceAsBytes(values)));
    c.words += n;
}

pub fn draw(d: *const gpu.Draw) bool {
    const first = for (&d.targets) |*t| {
        if (t.texture != 0) break objectOf(t.texture) orelse return false;
    } else objectOf(d.depth.texture) orelse return false;
    const client: u32 = first.client;
    const c = clientOf(client) orelse return false;
    if (d.count == 0 or d.instances == 0) return true;
    if (d.vertex_constant_count > 1024 or d.fragment_constant_count > 1024) return false;

    // What is copied first, as it may submit:
    var vertex_at: usize = 0;
    if (d.vertices_len > 0) vertex_at = stream(c, (d.vertices orelse return false)[0..d.vertices_len], 16) orelse return false;
    var index_at: usize = d.index_at;
    if (d.index_size != 0 and d.index_buffer == 0) {
        const p = d.indices orelse return false;
        const from = d.first * d.index_size;
        index_at = stream(c, p[from..][0 .. d.count * d.index_size], 4) orelse return false;
    }

    var p = d.program;
    if (p == 0) p = fixedProgram(c, client, d.fixed orelse return false);
    const prog = objectOf(p) orelse return false;
    if (prog.kind != .program) return false;

    // The commands of one draw stay in one batch, so nothing it uses
    // is written in between:
    room(c, 4096 + (d.vertex_constant_count + d.fragment_constant_count) * 4);

    if (!setTargets(c, &d.targets, &d.depth)) return false;
    var words: [40]u32 = undefined;
    words[0] = 0;
    for (0..3) |i| {
        words[1 + i] = @bitCast(d.scale[i]);
        words[4 + i] = @bitCast(d.offset[i]);
    }
    command(c, Cmd.viewport, 0, words[0..7]);
    const r = d.scissor;
    const x0: u32 = @intCast(std.math.clamp(r.x, 0, 65535));
    const y0: u32 = @intCast(std.math.clamp(r.y, 0, 65535));
    const x1: u32 = @intCast(std.math.clamp(r.x +| r.w, 0, 65535));
    const y1: u32 = @intCast(std.math.clamp(r.y +| r.h, 0, 65535));
    if (x1 <= x0 or y1 <= y0) return true;
    command(c, Cmd.scissor, 0, &.{ 0, x0 | y0 << 16, x1 | y1 << 16 });

    const F = gpu.DrawFlag;
    const f = d.flags;
    const blending: u32 = @intFromBool(f & F.blend != 0);
    const rt = blending | @intFromEnum(d.blend_op) << 1 | factor(d.blend_src) << 4 | factor(d.blend_dst) << 9 |
        @intFromEnum(d.blend_op_alpha) << 14 | factor(d.blend_src_alpha) << 17 | factor(d.blend_dst_alpha) << 22 |
        (d.color_mask & 15) << 27;
    bind(c, .blend, object(c, .blend, 0, &.{ @as(u32, @intFromBool(f & F.dither != 0)) << 2, 0, rt, rt, rt, rt, rt, rt, rt, rt }));

    var dsa: [4]u32 = @splat(0);
    if (f & F.depth_test != 0) dsa[0] |= 1 | @intFromEnum(d.depth_func) << 2;
    if (f & F.depth_write != 0) dsa[0] |= 2;
    if (f & F.alpha_test != 0) {
        dsa[0] |= 1 << 8 | @intFromEnum(d.alpha_func) << 9;
        dsa[3] = @bitCast(d.alpha_ref);
    }
    if (f & F.stencil != 0) {
        dsa[1] = stencilWord(&d.front);
        dsa[2] = stencilWord(&d.back);
        command(c, Cmd.stencil_ref, 0, &.{(d.front.ref & 0xFF) | (d.back.ref & 0xFF) << 8});
    }
    bind(c, .dsa, object(c, .dsa, 0, &dsa));

    const cull: u32 = switch (d.cull) {
        .clockwise => 1,
        .counterclockwise => 2,
        .both => 3,
        else => 0,
    };
    const offset = d.offset_factor != 0 or d.offset_units != 0;
    var rs: u32 = 1 << 1 | cull << 8 | 1 << 14 | 1 << 29;
    if (f & F.flat != 0) rs |= 1;
    if (f & F.zero_to_one != 0) rs |= 1 << 2;
    if (f & F.sprites != 0) rs |= 1 << 7;
    if (f & F.point_size != 0) rs |= 1 << 24;
    if (offset) rs |= 1 << 20;
    bind(c, .rasterizer, object(c, .rasterizer, 0, &.{
        rs,
        @bitCast(d.size_of_points),
        @intFromBool(f & F.sprites != 0),
        0,
        @bitCast(d.line_width),
        @bitCast(d.offset_units),
        @bitCast(d.offset_factor),
        0,
    }));
    if (blending != 0) command(c, Cmd.blend_color, 0, &.{ @bitCast(d.blend_color[0]), @bitCast(d.blend_color[1]), @bitCast(d.blend_color[2]), @bitCast(d.blend_color[3]) });

    inline for (.{ .{ 9, prog.res, 0 }, .{ 10, prog.fragment, 1 } }) |s| {
        if (c.bound[s[0]] != s[1]) {
            c.bound[s[0]] = s[1];
            command(c, Cmd.bind_shader, 0, &.{ s[1], s[2] });
        }
    }

    // One host buffer per attribute, each with its stride:
    const count = @min(d.attribute_count, gpu.max_attributes);
    var buffers: [gpu.max_attributes * 3]u32 = undefined;
    var elements: [gpu.max_attributes * 4]u32 = undefined;
    for (d.attributes[0..count], 0..) |*a, i| {
        elements[i * 4 ..][0..4].* = .{ 0, a.divisor, @intCast(i), vertexFormat(a.format) };
        var res = c.stream;
        var at = vertex_at + a.at;
        if (a.buffer != 0) {
            const o = objectOf(a.buffer) orelse return false;
            if (o.kind != .buffer) return false;
            o.batch = c.batch;
            res = o.res;
            at = a.at;
        }
        buffers[i * 3 ..][0..3].* = .{ a.stride, @intCast(at), res };
    }
    bind(c, .elements, object(c, .elements, 0, elements[0 .. count * 4]));
    command(c, Cmd.vertex_buffers, 0, buffers[0 .. count * 3]);

    var start_at = d.first;
    if (d.index_size != 0) {
        var res = c.stream;
        if (d.index_buffer != 0) {
            const o = objectOf(d.index_buffer) orelse return false;
            if (o.kind != .buffer) return false;
            o.batch = c.batch;
            res = o.res;
        } else start_at = 0;
        command(c, Cmd.index_buffer, 0, &.{ res, d.index_size, @intCast(index_at) });
    }

    if (!setTextures(c, &d.textures, 1) or !setTextures(c, &d.vertex_textures, 0)) return false;
    if (d.program == 0) {
        var values: [fixed.constant_count][4]f32 = undefined;
        fixed.constants(d.fixed.?, &values);
        setConstants(c, 1, &values);
    } else {
        if (d.vertex_constants) |v| if (d.vertex_constant_count > 0) setConstants(c, 0, v[0..d.vertex_constant_count]);
        if (d.fragment_constants) |v| if (d.fragment_constant_count > 0) setConstants(c, 1, v[0..d.fragment_constant_count]);
    }

    const mode: u32 = switch (d.primitive) {
        .points => 0,
        .lines => 1,
        .line_strip => 3,
        .triangles => 4,
        .triangle_strip => 5,
        .triangle_fan => 6,
        else => return false,
    };
    command(c, Cmd.draw, 0, &.{
        start_at,
        d.count,
        mode,
        @intFromBool(d.index_size != 0),
        d.instances,
        if (d.index_size != 0) @bitCast(d.base) else 0,
        0,
        0,
        0,
        0,
        0xFFFFFFFF,
        0,
    });
    if (c.words > command_words * 3 / 4) submit(c, false);
    return true;
}

pub fn clear(q: *const gpu.Clear) bool {
    const first = for (&q.targets) |*t| {
        if (t.texture != 0) break .{ objectOf(t.texture) orelse return false, t.level };
    } else .{ objectOf(q.depth.texture) orelse return false, q.depth.level };
    const o = first[0];
    if (o.kind != .texture) return false;
    const c = clientOf(o.client) orelse return false;
    const w: i32 = @intCast(@max(o.info.width >> @intCast(first[1]), 1));
    const h: i32 = @intCast(@max(o.info.height >> @intCast(first[1]), 1));
    const whole = q.area.x <= 0 and q.area.y <= 0 and q.area.x + q.area.w >= w and q.area.y + q.area.h >= h;
    const F = gpu.ClearFlag;
    if (whole and q.color_mask & 15 == 15 and q.stencil_write & 0xFF == 0xFF) {
        room(c, 64);
        if (!setTargets(c, &q.targets, &q.depth)) return false;
        room(c, 16);
        var bits: u32 = 0;
        if (q.flags & F.depth != 0) bits |= 1;
        if (q.flags & F.stencil != 0) bits |= 2;
        if (q.flags & F.color != 0) for (&q.targets, 0..) |t, i| {
            if (t.texture != 0) bits |= @as(u32, 4) << @intCast(i);
        };
        const z: u64 = @bitCast(@as(f64, q.z));
        command(c, Cmd.clear, 0, &.{ bits, @bitCast(q.color[0]), @bitCast(q.color[1]), @bitCast(q.color[2]), @bitCast(q.color[3]), @truncate(z), @truncate(z >> 32), q.stencil });
        return true;
    }
    // A part: a rectangle drawn in one color:
    if (c.solid == 0) {
        const vertex = [_]gpu.Ins{ .{ .op = .mov, .dst = .{ .file = .output }, .src = .{ .{ .file = .input }, .{}, .{} } }, .{ .op = .end } };
        const fragment = [_]gpu.Ins{ .{ .op = .mov, .dst = .{ .file = .output }, .src = .{ .{ .file = .constant }, .{}, .{} } }, .{ .op = .end } };
        c.solid = program(o.client, &.{ .code = &vertex, .count = 2, .inputs = 1 }, &.{ .code = &fragment, .count = 2, .outputs = 1, .constants = 1 });
        if (c.solid == 0) return false;
    }
    const corners = [_][4]f32{ .{ -1, -1, q.z, 1 }, .{ 3, -1, q.z, 1 }, .{ -1, 3, q.z, 1 } };
    const fw: f32 = @floatFromInt(w);
    const fh: f32 = @floatFromInt(h);
    var d: gpu.Draw = .{
        .targets = q.targets,
        .depth = q.depth,
        .scale = .{ fw / 2, fh / 2, 1 },
        .offset = .{ fw / 2, fh / 2, 0 },
        .scissor = q.area,
        .program = c.solid,
        .fragment_constants = @ptrCast(&q.color),
        .fragment_constant_count = 1,
        .vertices = std.mem.asBytes(&corners),
        .vertices_len = @sizeOf(@TypeOf(corners)),
        .attribute_count = 1,
        .count = 3,
        .color_mask = if (q.flags & F.color != 0) q.color_mask else 0,
        .flags = gpu.DrawFlag.zero_to_one,
    };
    d.attributes[0] = .{ .stride = 16 };
    if (q.flags & F.depth != 0) {
        d.flags |= gpu.DrawFlag.depth_test | gpu.DrawFlag.depth_write;
        d.depth_func = .always;
    }
    if (q.flags & F.stencil != 0) {
        d.flags |= gpu.DrawFlag.stencil;
        d.front = .{ .fail = .replace, .depth_fail = .replace, .pass = .replace, .ref = q.stencil, .write = q.stencil_write };
        d.back = d.front;
    }
    return draw(&d);
}

pub fn copy(to: u32, box: *const gpu.Box, from: u32, level: u32, face: u32, x: u32, y: u32) bool {
    const a = objectOf(to) orelse return false;
    const b = objectOf(from) orelse return false;
    if (a.kind != .texture or b.kind != .texture or a.client != b.client) return false;
    const c = clientOf(a.client) orelse return false;
    room(c, 14);
    a.batch = c.batch;
    b.batch = c.batch;
    command(c, Cmd.copy, 0, &.{ a.res, box.level, box.x, box.y, box.z, b.res, level, x, y, face, box.w, box.h, box.d });
    return true;
}

// Onto the screen; its client then submits
// (the host counts its rows from the last)
pub fn blitToScreen(id: u32, from: *const gpu.Rect, x: i32, y: i32, height: i32, flip: bool) bool {
    const o = objectOf(id) orelse return false;
    if (o.kind != .texture or from.w <= 0 or from.h <= 0) return false;
    const c = clientOf(o.client) orelse return false;
    room(c, 22);
    o.batch = c.batch;
    command(c, Cmd.blit, 0, &.{
        0xF,
        0,
        0,
        screen_res,
        0,
        2,
        @bitCast(x),
        @bitCast(height - y - from.h),
        0,
        @bitCast(from.w),
        @bitCast(from.h),
        1,
        o.res,
        0,
        formatOf(o.info.format),
        @bitCast(from.x),
        @bitCast(if (flip) from.y else from.y + from.h),
        0,
        @bitCast(from.w),
        @bitCast(if (flip) from.h else -from.h),
        1,
    });
    submit(c, false);
    return true;
}
