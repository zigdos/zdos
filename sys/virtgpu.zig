// VIRTGPU.SYS: virtio-gpu, the graphics card of virtual machines
const std = @import("std");
const builtin = @import("builtin");
const drv = @import("drv");
const gpu = drv.gpu;
const ring = @import("virtgpu/ring.zig");
const virgl = @import("virtgpu/virgl.zig");

pub const zdos_file_version = [4]u8{ 0, 1, 6, 0 };

export const zdos_driver_ids = [_]drv.PciId{
    .{ .vendor = 0x1AF4, .device = 0x1050 },
    .{ .vendor = 0, .device = 0 },
};

const Header = ring.Header;
const feature_virgl = 1;
const feature_edid = 2;

var api: *const drv.Api = undefined;
var three_d = false;
// The BIOS edition draws through VGA: the card keeps showing that
const has_screen = builtin.cpu.arch != .x86;
var card: gpu.Gpu = undefined;

// THE LOCK: calls come from any task

var held = std.atomic.Value(u32).init(0);

fn lock() void {
    var spins: u32 = 0;
    while (held.swap(1, .acquire) != 0) {
        spins += 1;
        if (spins % 256 == 0) api.yield() else std.atomic.spinLoopHint();
    }
}

fn unlock() void {
    ring.bell(false);
    held.store(0, .release);
}

// More of the frame follows
fn unlockSoon() void {
    ring.bell(true);
    held.store(0, .release);
}

// THE SCREEN

const Rect = extern struct { x: u32 = 0, y: u32 = 0, w: u32, h: u32 };
const Create2d = extern struct { header: Header, res: u32, format: u32, w: u32, h: u32 };
const Backing = extern struct { header: Header, res: u32, count: u32 = 1, address: u64, len: u32, pad: u32 = 0 };
const Scanout = extern struct { header: Header, r: Rect, scanout: u32 = 0, res: u32 };
const Flush = extern struct { header: Header, r: Rect, res: u32, pad: u32 = 0 };
const Transfer2d = extern struct { header: Header, r: Rect, offset: u64, res: u32, pad: u32 = 0 };
const Resource = extern struct { header: Header, res: u32, pad: u32 = 0 };
const Display = extern struct { r: Rect, enabled: u32, flags: u32 };

const bgrx = 2;
const bgra = 1;
const cursor_res = 1;
const refresh_us = 60_000;

var width: u32 = 0;
var height: u32 = 0;
var serial: u32 = 0;
var pixels: ?[*]align(4096) u8 = null;
var pixel_pages: usize = 0;
var screen_res: u32 = 2; // 2 and 3 in turn

const modes = [_][2]u32{
    .{ 640, 480 },   .{ 800, 600 },   .{ 1024, 768 },  .{ 1280, 720 },
    .{ 1280, 800 },  .{ 1280, 1024 }, .{ 1366, 768 },  .{ 1600, 900 },
    .{ 1680, 1050 }, .{ 1920, 1080 }, .{ 1920, 1200 }, .{ 2560, 1440 },
    .{ 3840, 2160 },
};

fn setSize(w: u32, h: u32) bool {
    const bytes = @as(usize, w) * h * 4;
    const pages = (bytes + 4095) / 4096;
    const mem = api.alloc_pages(pages) orelse return false;
    const res = screen_res ^ 1;
    const ok = ring.ask(&Create2d{ .header = .{ .kind = 0x101 }, .res = res, .format = bgrx, .w = w, .h = h }, null, null) and
        ring.ask(&Backing{ .header = .{ .kind = 0x106 }, .res = res, .address = @intFromPtr(mem), .len = @intCast(pages * 4096) }, null, null) and
        ring.ask(&Scanout{ .header = .{ .kind = 0x103 }, .r = .{ .w = w, .h = h }, .res = res }, null, null);
    if (!ok) {
        _ = ring.ask(&Resource{ .header = .{ .kind = 0x102 }, .res = res }, null, null);
        api.free_pages(mem, pages);
        return false;
    }
    if (pixels) |old| {
        _ = ring.ask(&Resource{ .header = .{ .kind = 0x102 }, .res = screen_res }, null, null);
        api.free_pages(old, pixel_pages);
    }
    pixels = mem;
    pixel_pages = pages;
    screen_res = res;
    width = w;
    height = h;
    serial += 1;
    virgl.screen_res = res;
    if (three_d) virgl.attachScreen();
    return true;
}

// The size of the host window
fn wantedSize() [2]u32 {
    const page = api.alloc_pages(1) orelse return .{ 1024, 768 };
    defer api.free_pages(page, 1);
    const len = @sizeOf(Header) + 16 * @sizeOf(Display);
    if (!ring.ask(&Header{ .kind = 0x100 }, null, page[0..len])) return .{ 1024, 768 };
    const d: *const Display = @ptrCast(@alignCast(page + @sizeOf(Header)));
    if (d.enabled == 0 or d.r.w < 320 or d.r.h < 200) return .{ 1024, 768 };
    return .{ d.r.w, d.r.h };
}

fn screen(_: ?*anyopaque, out: *gpu.Screen) callconv(drv.cc) bool {
    out.* = .{ .base = @intFromPtr(pixels orelse return false), .width = width, .height = height, .pitch = width * 4, .serial = serial };
    return true;
}

fn show(x: u32, y: u32, w: u32, h: u32) u32 {
    return ring.send(&Flush{ .header = .{ .kind = 0x104 }, .r = .{ .x = x, .y = y, .w = w, .h = h }, .res = screen_res }, null, null);
}

fn clip(r: *const gpu.Rect) ?Rect {
    const x0 = std.math.clamp(r.x, 0, @as(i32, @intCast(width)));
    const y0 = std.math.clamp(r.y, 0, @as(i32, @intCast(height)));
    const x1 = std.math.clamp(r.x +| r.w, 0, @as(i32, @intCast(width)));
    const y1 = std.math.clamp(r.y +| r.h, 0, @as(i32, @intCast(height)));
    if (x1 <= x0 or y1 <= y0) return null;
    return .{ .x = @intCast(x0), .y = @intCast(y0), .w = @intCast(x1 - x0), .h = @intCast(y1 - y0) };
}

fn update(_: ?*anyopaque, r: *const gpu.Rect) callconv(drv.cc) void {
    lock();
    defer unlock();
    const c = clip(r) orelse return;
    const offset = (@as(u64, c.y) * width + c.x) * 4;
    _ = ring.send(&Transfer2d{ .header = .{ .kind = 0x105 }, .r = c, .offset = offset, .res = screen_res }, null, null);
    _ = show(c.x, c.y, c.w, c.h);
}

fn mode(_: ?*anyopaque, index: u32, w: *u32, h: *u32) callconv(drv.cc) bool {
    if (index >= modes.len) return false;
    w.*, h.* = modes[index];
    return true;
}

fn setMode(_: ?*anyopaque, w: u32, h: u32) callconv(drv.cc) bool {
    lock();
    defer unlock();
    if (w < 320 or h < 200 or w > 8192 or h > 8192) return false;
    if (w == width and h == height) return true;
    if (three_d) _ = virgl.finishAll();
    return setSize(w, h);
}

// THE CURSOR

const Cursor = extern struct { header: Header, scanout: u32 = 0, x: u32, y: u32, pad: u32 = 0, res: u32 = 0, hot_x: u32 = 0, hot_y: u32 = 0, pad2: u32 = 0 };

var cursor_pixels: ?[*]align(4096) u8 = null;
var cursor_at: [2]u32 = .{ 0, 0 };

fn cursor(_: ?*anyopaque, image: ?[*]const u32, hot_x: u32, hot_y: u32) callconv(drv.cc) bool {
    lock();
    defer unlock();
    const p = image orelse {
        ring.sendCursor(&Cursor{ .header = .{ .kind = 0x300 }, .x = cursor_at[0], .y = cursor_at[1] });
        return true;
    };
    if (cursor_pixels == null) {
        const mem = api.alloc_pages(4) orelse return false;
        if (!ring.ask(&Create2d{ .header = .{ .kind = 0x101 }, .res = cursor_res, .format = bgra, .w = 64, .h = 64 }, null, null) or
            !ring.ask(&Backing{ .header = .{ .kind = 0x106 }, .res = cursor_res, .address = @intFromPtr(mem), .len = 16384 }, null, null))
        {
            api.free_pages(mem, 4);
            return false;
        }
        cursor_pixels = mem;
    }
    @memcpy(cursor_pixels.?[0..16384], std.mem.sliceAsBytes(p[0..4096]));
    if (!ring.ask(&Transfer2d{ .header = .{ .kind = 0x105 }, .r = .{ .w = 64, .h = 64 }, .offset = 0, .res = cursor_res }, null, null)) return false;
    ring.sendCursor(&Cursor{ .header = .{ .kind = 0x300 }, .x = cursor_at[0], .y = cursor_at[1], .res = cursor_res, .hot_x = hot_x, .hot_y = hot_y });
    return true;
}

fn cursorMove(_: ?*anyopaque, x: i32, y: i32) callconv(drv.cc) void {
    lock();
    defer unlock();
    cursor_at = .{ @intCast(@max(x, 0)), @intCast(@max(y, 0)) };
    ring.sendCursor(&Cursor{ .header = .{ .kind = 0x301 }, .x = cursor_at[0], .y = cursor_at[1] });
}

// 3D

fn open(_: ?*anyopaque) callconv(drv.cc) u32 {
    if (!three_d) return 0;
    lock();
    defer unlock();
    return virgl.open();
}

fn close(_: ?*anyopaque, client: u32) callconv(drv.cc) void {
    lock();
    defer unlock();
    virgl.close(client);
}

fn buffer(_: ?*anyopaque, client: u32, size: usize) callconv(drv.cc) gpu.Handle {
    lock();
    defer unlock();
    return virgl.buffer(client, size);
}

fn bufferWrite(_: ?*anyopaque, b: gpu.Handle, at: usize, data: [*]const u8, len: usize, _: bool) callconv(drv.cc) bool {
    lock();
    defer unlock();
    return virgl.bufferWrite(b, at, data[0..len]);
}

fn free(_: ?*anyopaque, h: gpu.Handle) callconv(drv.cc) void {
    lock();
    defer unlock();
    virgl.free(h);
}

fn texture(_: ?*anyopaque, client: u32, d: *const gpu.TextureInfo) callconv(drv.cc) gpu.Handle {
    lock();
    defer unlock();
    return virgl.texture(client, d);
}

fn textureWrite(_: ?*anyopaque, x: gpu.Handle, box: *const gpu.Box, data: [*]const u8, pitch: usize) callconv(drv.cc) bool {
    lock();
    defer unlock();
    return virgl.textureMove(x, box, @constCast(data), pitch, false);
}

fn textureRead(_: ?*anyopaque, x: gpu.Handle, box: *const gpu.Box, data: [*]u8, pitch: usize) callconv(drv.cc) bool {
    lock();
    defer unlock();
    return virgl.textureMove(x, box, data, pitch, true);
}

fn textureCopy(_: ?*anyopaque, to: gpu.Handle, box: *const gpu.Box, from: gpu.Handle, level: u32, face: u32, x: u32, y: u32) callconv(drv.cc) bool {
    lock();
    defer unlock();
    return virgl.copy(to, box, from, level, face, x, y);
}

fn program(_: ?*anyopaque, client: u32, vertex: *const gpu.Shader, fragment: *const gpu.Shader) callconv(drv.cc) gpu.Handle {
    lock();
    defer unlock();
    return virgl.program(client, vertex, fragment);
}

fn draw(_: ?*anyopaque, d: *const gpu.Draw) callconv(drv.cc) bool {
    lock();
    defer unlockSoon();
    return virgl.draw(d);
}

fn clear(_: ?*anyopaque, c: *const gpu.Clear) callconv(drv.cc) bool {
    lock();
    defer unlockSoon();
    return virgl.clear(c);
}

fn flush(_: ?*anyopaque) callconv(drv.cc) void {
    lock();
    defer unlock();
    virgl.flushAll();
}

fn finish(_: ?*anyopaque) callconv(drv.cc) bool {
    lock();
    defer unlock();
    return virgl.finishAll();
}

var presented: u32 = 0;

fn present(_: ?*anyopaque, x: gpu.Handle, from: *const gpu.Rect, sx: i32, sy: i32, flip: bool) callconv(drv.cc) bool {
    lock();
    defer unlock();
    // The blit isn't clipped: only what fits:
    if (sx < 0 or sy < 0 or sx +| from.w > width or sy +| from.h > height) return false;
    // No program draws frames ahead of the screen:
    if (!ring.wait(presented)) return false;
    if (!virgl.blitToScreen(x, from, sx, sy, @intCast(height), flip)) return false;
    presented = show(@intCast(sx), @intCast(sy), @intCast(from.w), @intCast(from.h));
    return true;
}

export fn zdos_driver_init(a: *const drv.Api, dev: *const drv.Device) callconv(drv.cc) bool {
    api = a;
    if (!ring.start(a, dev, feature_virgl | feature_edid)) return false;
    const capsets = ring.configWord(12);
    if (ring.device.features & feature_virgl != 0 and capsets > 0) three_d = virgl.start(capsets);
    if (has_screen) {
        // QEMU's window shows the reset at its next refresh, and
        // a 3D screen set before that stays black:
        if (three_d) api.delay_us(refresh_us);
        const size = wantedSize();
        if (!setSize(size[0], size[1])) return false;
    }

    const F = gpu.Feature;
    card = .{
        .features = if (has_screen) F.screen | F.cursor else 0,
        .open = &open,
        .close = &close,
        .buffer = &buffer,
        .buffer_write = &bufferWrite,
        .buffer_free = &free,
        .texture = &texture,
        .texture_write = &textureWrite,
        .texture_read = &textureRead,
        .texture_free = &free,
        .texture_copy = &textureCopy,
        .program = &program,
        .program_free = &free,
        .draw = &draw,
        .clear = &clear,
        .flush = &flush,
        .finish = &finish,
        .screen = &screen,
        .update = &update,
        .mode = &mode,
        .set_mode = &setMode,
        .cursor = &cursor,
        .cursor_move = &cursorMove,
    };
    const name: []const u8 = if (three_d) "virtio-gpu: 3D, on host GPU" else "virtio-gpu: no 3D, CPU draws";
    api.log(name.ptr, name.len);
    api.log("\n", 1);
    @memcpy(card.name[0..name.len], name);
    card.name_len = @intCast(name.len);
    if (three_d) {
        card.features |= F.programs | F.any_size | F.dxt | F.cube | F.volume | F.float_targets | F.instances;
        card.textures = 16;
        card.vertex_textures = 4;
        card.max_size = virgl.max_size;
        card.max_targets = gpu.max_targets;
        card.vertex_constants = 1024;
        card.fragment_constants = 1024;
        card.varyings = 14;
        if (has_screen) {
            card.features |= F.present;
            card.present = &present;
        }
    }
    return api.register_gpu(&card);
}
