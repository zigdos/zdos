// Virtio queues for commands (with data and an answer) and the cursor.
// Callers hold the driver lock.
const std = @import("std");
const drv = @import("drv");
const mmio = @import("../common/mmio.zig");
const virtio = @import("../common/virtio.zig");
const Queue = virtio.Queue;

pub const Header = extern struct {
    kind: u32,
    flags: u32 = 0,
    fence: u64 = 0,
    context: u32 = 0,
    pad: u32 = 0,
};
pub const flag_fence = 1;

const slot_count = 32;
var in_use: u32 = slot_count; // a power of 2: each takes 3 of the queue
const slot_bytes = 512; // the command, then the answer
const answer_at = 256;

pub var api: *const drv.Api = undefined;
pub var device: virtio.Device = .{};

var control: Queue = .{};
var cursor: Queue = .{};
var slots: [*]align(4096) u8 = undefined;
var serials: [slot_count]u32 = @splat(0);
var busy: [slot_count]bool = @splat(false);
var next_serial: u32 = 0;
pub var hung = false;

pub fn start(a: *const drv.Api, dev: *const drv.Device, wanted: u32) bool {
    api = a;
    if (!device.start(api, dev, wanted)) return false;
    slots = api.alloc_pages(slot_count * slot_bytes / 4096) orelse return false;
    if (!device.addQueue(api, &control, 0) or !device.addQueue(api, &cursor, 1)) return false;
    in_use = @min(slot_count, @as(u32, 1) << std.math.log2_int(u32, control.size / 3));
    device.ready();
    return true;
}

pub fn configWord(at: usize) u32 {
    return mmio.read32(device.config + at);
}

pub fn setConfigWord(at: usize, v: u32) void {
    mmio.write32(device.config + at, v);
}

// Tells the host what was sent: a slow exit to it. A busy host
// is told later if more calls follow (soon).
pub fn bell(soon: bool) void {
    const owed = control.offered -% control.told;
    if (owed == 0) return;
    if (soon and owed < 8 and mmio.read16(control.used() + 2) != control.told) return;
    control.ring();
}

fn collect() void {
    while (control.take()) |id| {
        const s = id / 3;
        if (s < slot_count) busy[s] = false;
    }
}

// Spins first: most answers come within microseconds
fn until(comptime ready: fn (u32) bool, arg: u32) bool {
    if (hung) return false;
    collect();
    if (ready(arg)) return true;
    bell(false);
    var spins: u32 = 0;
    const from = api.millis();
    while (true) : (spins +%= 1) {
        collect();
        if (ready(arg)) return true;
        std.atomic.spinLoopHint();
        if (spins < 2000) continue;
        if (api.millis() -% from > 10_000) {
            hung = true;
            api.log("VIRTGPU: the host doesn't answer\n", 33);
            return false;
        }
        api.yield();
    }
}

fn slotFree(s: u32) bool {
    return !busy[s];
}

pub fn done(serial: u32) bool {
    const s = serial % in_use;
    return serial == 0 or serials[s] != serial or !busy[s];
}

pub fn wait(serial: u32) bool {
    return until(struct {
        fn f(n: u32) bool {
            return done(n);
        }
    }.f, serial);
}

// Sends cmd and data (physically contiguous; it stays until done);
// the answer goes to out, else into the slot. 0: the card hangs.
pub fn send(cmd: anytype, data: ?[]const u8, out: ?[]u8) u32 {
    const bytes = std.mem.asBytes(cmd);
    comptime std.debug.assert(@sizeOf(@TypeOf(cmd.*)) <= answer_at);
    next_serial +%= 1;
    if (next_serial == 0) next_serial = in_use;
    const s = next_serial % in_use;
    if (!until(slotFree, s)) return 0;
    const at = slots + s * slot_bytes;
    @memcpy(at[0..bytes.len], bytes);
    const head: u16 = @intCast(s * 3);
    const d = control.descs()[head..][0..3];
    d[0] = .{ .addr = @intFromPtr(at), .len = bytes.len, .flags = 1, .next = head + 1 };
    if (data) |x| d[1] = .{ .addr = @intFromPtr(x.ptr), .len = @intCast(x.len), .flags = 1, .next = head + 2 } else d[0].next = head + 2;
    const answer: []u8 = out orelse at[answer_at..][0..@sizeOf(Header)];
    std.mem.writeInt(u32, answer[0..4], 0, .little);
    d[2] = .{ .addr = @intFromPtr(answer.ptr), .len = @intCast(answer.len), .flags = 2, .next = 0 };
    serials[s] = next_serial;
    busy[s] = true;
    control.offer(head);
    return next_serial;
}

// Sends and waits: true if the card did it
pub fn ask(cmd: anytype, data: ?[]const u8, out: ?[]u8) bool {
    const serial = send(cmd, data, out);
    if (serial == 0 or !wait(serial)) return false;
    const answer = out orelse (slots + serial % in_use * slot_bytes + answer_at)[0..@sizeOf(Header)];
    return mmio.read32(@intFromPtr(answer.ptr)) >> 8 == 0x11;
}

var cursor_slots: ?[*]align(4096) u8 = null;

// No answer is read; a full queue drops it (a move)
pub fn sendCursor(cmd: anytype) void {
    if (cursor_slots == null) cursor_slots = api.alloc_pages(1) orelse return;
    while (cursor.take()) |_| {}
    if (cursor.offered -% cursor.taken >= 16) return;
    const bytes = std.mem.asBytes(cmd);
    const s: u16 = cursor.offered % 16;
    const at = cursor_slots.? + @as(usize, s) * 256;
    @memcpy(at[0..bytes.len], bytes);
    cursor.descs()[s] = .{ .addr = @intFromPtr(at), .len = bytes.len, .flags = 0, .next = 0 };
    cursor.offer(s);
    cursor.ring();
}
