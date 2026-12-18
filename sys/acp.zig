// ACP.SYS: the microphones built into Ryzen laptops, on the AMD
// Audio Coprocessor (the revisions in chips): 48000 Hz, two
// 32-bit channels, into a 32 KiB ring the coprocessor sees
// through its own page table. Polled. Not every revision tells
// whether microphones are wired to it.
const std = @import("std");
const builtin = @import("builtin");
const drv = @import("drv");

export const zdos_driver_ids = [_]drv.PciId{
    .{ .vendor = 0x1022, .device = 0x15E2 },
    .{ .vendor = 0, .device = 0 },
};

var api: *const drv.Api = undefined;
var regs: usize = 0;

// REGISTERS: offsets in BAR 0

const ATU_PAGE_SIZE = 0x0C00; // group 1
const ATU_BASE = 0x0C04;
const ATU_CTRL = 0x0C40;
const SOFT_RESET = 0x1000;
const CONTROL = 0x1004;
const DSP_CLOCK = 0x1014; // revision 63 on: 0 while in use
const INTR_ENABLE = 0x1A00;
const INTR_CONTROL = 0x1A04;
const INTR_STATUS = 0x1A0C;
const PIN_CONFIG = 0x1440;
const PDM_ENABLE = 0x2C04;
const PDM_DMA_ENABLE = 0x2C08; // bit 0 on, bit 1 running
const RING_ADDRESS = 0x2C0C;
const RING_SIZE = 0x2C10;
const COUNT_HIGH = 0x2C18; // bytes since the reset
const COUNT_LOW = 0x2C1C;
const WATERMARK = 0x2C20;
const FIFO_FLUSH = 0x2C24;
const CHANNELS = 0x2C28;
const DECIMATION = 0x2C2C;
const MISC = 0x2C5C; // bits 3-4: gain
const PDM_CLOCK = 0x2C60;
const PAGE_TABLE = 0x10000;

const bar_size = 0x40000;
const ring_address = 0x0400_0000; // and the ring

// What differs between revisions
const Chip = struct {
    revisions: []const u8,
    power: u16 = 0x1024, // the power switch; its status (0: on) follows
    power_on: u32 = 1,
    clock: ?u16 = 0x102C, // the clock select
    dsp_clock: bool = false,
    table: u32 = 0x0380_0000, // the page table, as the coprocessor sees it
    // Pin settings without microphones, or with them (with_pins)
    pins: []const u8 = &.{},
    with_pins: bool = false,
};
const chips = [_]Chip{
    .{ .revisions = &.{0x01}, .power = 0x141C, .clock = 0x1424, .table = 0x0205_0000 },
    .{ .revisions = &.{ 0x60, 0x6F }, .pins = &.{ 0, 1, 2, 3, 9, 15 } },
    .{ .revisions = &.{0x62}, .pins = &.{ 0, 1, 2, 3, 9, 10, 11, 12, 13, 14, 15 } },
    .{ .revisions = &.{0x63}, .clock = null, .dsp_clock = true, .pins = &.{ 4, 5, 6, 7, 8, 10, 11, 12, 13, 14 }, .with_pins = true },
    .{ .revisions = &.{ 0x70, 0x71, 0x72 }, .power_on = 0x1F, .clock = null, .dsp_clock = true, .pins = &.{ 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 17, 18, 19, 20 }, .with_pins = true },
};
var chip: *const Chip = &chips[0];

fn read(off: usize) u32 {
    return switch (builtin.cpu.arch) {
        .x86, .x86_64 => asm volatile ("movl (%[a]), %[r]"
            : [r] "=r" (-> u32),
            : [a] "r" (regs + off),
            : "memory"
        ),
        else => 0,
    };
}

fn write(off: usize, v: u32) void {
    switch (builtin.cpu.arch) {
        .x86, .x86_64 => asm volatile ("movl %[v], (%[a])"
            :
            : [v] "r" (v),
              [a] "r" (regs + off),
            : "memory"
        ),
        else => {},
    }
}

// Until the masked bits are want; false after ms.
fn wait(off: usize, mask: u32, want: u32, ms: u64) bool {
    const until = api.millis() + ms;
    while (read(off) & mask != want) {
        if (api.millis() > until) return false;
        api.delay_us(5);
    }
    return true;
}

// POWER

fn reset() bool {
    write(SOFT_RESET, 1);
    const until = api.millis() + 5;
    while (read(SOFT_RESET) & 0x0001_0001 == 0 and api.millis() <= until) api.delay_us(1);
    write(SOFT_RESET, 0);
    return wait(SOFT_RESET, 0xFFFF_FFFF, 0, 5);
}

fn powerOn() bool {
    if (read(chip.power + 4) != 0) {
        write(chip.power, chip.power_on);
        if (!wait(chip.power + 4, 0xFFFF_FFFF, 0, 5)) return false;
    }
    write(CONTROL, 1);
    if (!reset()) return false;
    if (chip.clock) |c| write(c, 3);
    if (chip.dsp_clock) write(DSP_CLOCK, 0);
    write(INTR_CONTROL, 0);
    write(INTR_ENABLE, 0);
    return true;
}

fn powerOff() void {
    _ = reset();
    if (chip.clock) |c| write(c, 0);
    write(CONTROL, 0);
    if (chip.dsp_clock) write(DSP_CLOCK, 1);
}

// PCI power state D0 (firmware may leave it in D3).
fn wake(dev: *const drv.Device) void {
    var at: u16 = @intCast(api.pci_read(dev, 0x34) & 0xFC);
    for (0..48) |_| {
        if (at == 0) return;
        const cap = api.pci_read(dev, at);
        if (cap & 0xFF == 1) { // power management
            const state = api.pci_read(dev, at + 4);
            if (state & 3 == 0) return;
            api.pci_write(dev, at + 4, state & ~@as(u32, 3));
            return api.delay_us(10_000);
        }
        at = @intCast((cap >> 8) & 0xFC);
    }
}

// RECORDING

const frame_bytes = 8;
const ring_bytes = 32 * 1024;
const lag = 512; // bytes the coprocessor may still hold

var ring: ?[*]align(4096) u8 = null;
var recording = false;
var base: u64 = 0; // the count at the start
var taken: u64 = 0;
var level: i64 = 1 << 8; // 24.8

fn count() u64 {
    while (true) {
        const high = read(COUNT_HIGH);
        const low = read(COUNT_LOW);
        if (read(COUNT_HIGH) == high) return @as(u64, high) << 32 | low;
    }
}

fn plugged(_: ?*anyopaque, _: u32) callconv(drv.cc) bool {
    return true;
}

fn start(_: ?*anyopaque, _: u32, rate: u32) callconv(drv.cc) bool {
    if (rate != 48000) return false;
    stop(null);
    if (ring == null) ring = api.alloc_pages(ring_bytes / 4096);
    const buf = ring orelse return false;
    if (!powerOn()) return false;
    // The ring pages, each valid (bit 63):
    write(ATU_BASE, chip.table | 1 << 31);
    write(ATU_PAGE_SIZE, 2); // 4 KiB
    for (0..ring_bytes / 4096) |i| {
        const page: u64 = @intFromPtr(buf) + i * 4096;
        write(PAGE_TABLE + i * 8, @truncate(page));
        write(PAGE_TABLE + i * 8 + 4, @as(u32, @truncate(page >> 32)) | 1 << 31);
    }
    write(RING_ADDRESS, ring_address);
    write(RING_SIZE, ring_bytes);
    write(WATERMARK, ring_bytes / 4);
    write(ATU_CTRL, 1);
    write(CHANNELS, 0); // two
    write(DECIMATION, 2); // 48000 Hz
    write(PDM_CLOCK, 7);
    write(MISC, read(MISC) | 3 << 3);
    base = count();
    taken = 0;
    write(PDM_ENABLE, 1);
    write(PDM_DMA_ENABLE, 1);
    if (!wait(PDM_DMA_ENABLE, 2, 2, 100)) {
        powerOff();
        return false;
    }
    recording = true;
    return true;
}

// 32-bit samples at their level, as 16 bits.
fn take(_: ?*anyopaque, to: [*]u8, len: usize) callconv(drv.cc) usize {
    const buf = ring orelse return 0;
    if (!recording) return 0;
    const ready = (count() -% base -| lag) & ~@as(u64, frame_bytes - 1);
    // Read too late, the oldest part is written over:
    taken = @max(taken, ready -| (ring_bytes - 4096));
    const frames: usize = @min(len / 4, @as(usize, @intCast((ready - taken) / frame_bytes)));
    for (0..frames * 2) |i| {
        const at: usize = @intCast((taken + i * 4) % ring_bytes);
        const s: i64 = std.mem.readInt(i32, buf[at..][0..4], .little);
        const v = std.math.clamp((s * level) >> 24, -32768, 32767);
        std.mem.writeInt(i16, to[i * 2 ..][0..2], @intCast(v), .little);
    }
    taken += frames * frame_bytes;
    return frames * 4;
}

fn stop(_: ?*anyopaque) callconv(drv.cc) void {
    if (!recording) return;
    recording = false;
    write(PDM_DMA_ENABLE, 2); // ends
    _ = wait(PDM_DMA_ENABLE, 2, 0, 100);
    write(PDM_ENABLE, 0);
    write(FIFO_FLUSH, 1);
    powerOff();
}

// 50: as recorded, 100: four times that.
fn setVolume(_: ?*anyopaque, percent: u32) callconv(drv.cc) void {
    const p: u32 = @min(percent, 100);
    level = p * p * 256 / 2500;
}

const name = "AMD Audio Coprocessor";
const input: drv.SoundInput = .{
    .inputs = 1 << drv.sound_input.builtin,
    .name_len = name.len,
    .name = name.* ++ [_]u8{0} ** (32 - name.len),
    .plugged = plugged,
    .start = start,
    .read = take,
    .stop = stop,
    .set_volume = setVolume,
};

fn log(comptime fmt: []const u8, args: anytype) void {
    var line: [96]u8 = undefined;
    const text = std.fmt.bufPrint(&line, "ACP: " ++ fmt ++ "\n", args) catch return;
    api.log(text.ptr, text.len);
}

export fn zdos_driver_init(a: *const drv.Api, dev: *const drv.Device) callconv(drv.cc) bool {
    api = a;
    if (builtin.cpu.arch != .x86 and builtin.cpu.arch != .x86_64) return false;
    if (api.slots * @sizeOf(usize) < @offsetOf(drv.Api, "register_sound_input")) return false;
    const revision: u8 = @truncate(api.pci_read(dev, 8));
    chip = for (&chips) |*c| {
        if (std.mem.indexOfScalar(u8, c.revisions, revision) != null) break c;
    } else {
        log("revision {X} is not known", .{revision});
        return false;
    };
    const phys = dev.bars[0] & ~@as(u64, 0xF);
    if (phys == 0 or phys > std.math.maxInt(usize) or !api.map_device(phys, bar_size)) return false;
    regs = @intCast(phys);
    api.pci_enable(dev);
    wake(dev);
    if (!powerOn()) {
        log("no power", .{});
        return false;
    }
    const pins = read(PIN_CONFIG);
    powerOff();
    // They may be wired to other audio chips instead:
    const listed = pins < 256 and std.mem.indexOfScalar(u8, chip.pins, @intCast(pins)) != null;
    if (listed != chip.with_pins) {
        log("no microphones, pins {d}", .{pins});
        return false;
    }
    log("revision {X}, pins {d}, records", .{ revision, pins });
    return api.register_sound_input(&input);
}
