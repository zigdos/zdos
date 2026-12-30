// \SYSTEM\DRIVERS\*.SYS on the boot drive, loaded at startup on
// metal and BIOS for the PCI devices their ID tables name.
// One that drives nothing is unloaded again. File system
// drivers load on any edition, when a volume needs one; UEFI
// loads the others only for the devices its backend names.
const std = @import("std");
const platform = @import("../platform.zig");
const fs = @import("fs.zig");
const con = @import("console.zig");
const loader = @import("loader.zig");
const drv = @import("drv.zig");
const sound = @import("sound.zig");
const gpus = @import("gpus.zig");
const pci = @import("../drivers/pcie/pci.zig");
const fsd = @import("../drivers/filesystems.zig");
const config = @import("config.zig");
const links = @import("../net/links.zig");

pub const available = platform.has_own_drivers;
const folder = "\\SYSTEM\\DRIVERS";
const at_ids = 64; // the header's ID table field (sdk/linkers/sys-*.ld)
const max_devices = 64;
// ISA cards (probe drivers, ISA DMA): the BIOS edition only
const isa = @hasDecl(platform.memory, "allocIsaDma");
// Devices of the board's chip: boards with a device tree
const board = @hasDecl(platform.own_drivers, "boardDevices") and platform.own_drivers.has_board;

// The cards drivers registered, for src/net/card.zig
pub const max_net_cards = 8;
pub var net_cards: [max_net_cards]*const drv.NetCard = undefined;
pub var net_card_count: usize = 0;
// net_interrupts' control and device, per card (null: polled)
pub var net_controls: [max_net_cards]?drv.NetControl = @splat(null);
pub var net_devices: [max_net_cards]NetDevice = undefined;
// On PCI, or of the board's chip with its registers there
pub const NetDevice = union(enum) { pci: pci.PciDeviceLocation, board: u64 };
// net_promiscuous' switch, per card (null: own frames only)
pub var net_promiscuous: [max_net_cards]?drv.NetPromiscuous = @splat(null);
// The sound card, and the USB outputs plugged in, for sound.zig
pub var sound_card: ?*const drv.SoundCard = null;
pub var usb_outputs: [2]?*const drv.SoundCard = @splat(null);
// What records, for record.zig
pub const max_sound_inputs = 8;
pub var sound_inputs: [max_sound_inputs]*const drv.SoundInput = undefined;
pub var sound_input_count: usize = 0;

var devices: [max_devices]drv.Device = undefined;
var locations: [max_devices]pci.PciDeviceLocation = undefined;
var device_count: usize = 0;
var taken = [_]bool{false} ** max_devices;
var started = false;

// Loaded drivers with a start for no_vendor
const Deviceless = struct { init: drv.Init, name: [32]u8, len: usize };
var deviceless: [4]Deviceless = undefined;
var deviceless_count: usize = 0;
const no_device: drv.Device = .{ .segment = 0, .bus = 0, .slot = 0, .func = 0, .vendor = drv.no_vendor, .device = 0, .class = 0, .subclass = 0, .prog_if = 0, .bars = @splat(0) };

pub fn loadAll() void {
    defer started = true;
    if (!available) return;
    const d = fs.bootDrive() orelse return;
    var path: fs.Path = .{};
    path.set(folder);
    var it = fs.openDir(d, &path) catch return;
    defer it.close();
    device_count = 0;
    if (@hasDecl(platform.own_drivers, "scan")) platform.own_drivers.scan(&found) else pci.PciScanner.scanBus(&found);
    if (board) platform.own_drivers.boardDevices(&foundOnBoard);
    while (it.next() catch null) |e| {
        const name = e.name();
        if (!std.ascii.endsWithIgnoreCase(name, ".SYS")) continue;
        var buf: [fs.max_path]u8 = undefined;
        const file = std.fmt.bufPrint(&buf, "{s}\\{s}", .{ folder, name }) catch continue;
        // File system drivers: fileSystemsNeeded
        var ids: [32]drv.PciId = undefined;
        const n = peekIds(d, file, &ids);
        if (n > 0 and ids[0].vendor == drv.fs_vendor) continue;
        // A list that fits tells; a longer one once loaded:
        if (n > 0 and n < ids.len and !hasDevice(ids[0..n])) continue;
        loadOne(d, file, name);
    }
}

fn found(p: pci.PciDeviceLocation) void {
    if (device_count == max_devices) return;
    var dev: drv.Device = .{
        .segment = p.segment,
        .bus = p.bus,
        .slot = p.slot,
        .func = p.func,
        .vendor = p.vendor_id,
        .device = p.device_id,
        .class = p.class_id,
        .subclass = p.subclass_id,
        .prog_if = p.prog_if,
        .bars = undefined,
    };
    for (&dev.bars, 0..) |*b, i| {
        b.* = p.readBar(@intCast(i));
        // I/O BARs keep bit 0, as drv.Device says (readBar drops it)
        const raw = pci.pciReadConfigDwordInSegment(p.segment, p.bus, p.slot, p.func, 0x10 + @as(u16, @intCast(i)) * 4);
        if (raw != 0xFFFF_FFFF and raw & 1 != 0) b.* |= 1;
    }
    devices[device_count] = dev;
    locations[device_count] = p;
    device_count += 1;
}

// Whether a driver with these IDs has something to drive here
fn hasDevice(ids: []const drv.PciId) bool {
    const room = ids.len * @sizeOf(drv.PciId);
    if (isa and names(ids.ptr, room, drv.probe_vendor)) return true;
    if (names(ids.ptr, room, drv.no_vendor)) return true;
    for (devices[0..device_count], 0..) |*dev, i| {
        if (!taken[i] and matches(ids.ptr, room, dev)) return true;
    }
    return false;
}

fn foundOnBoard(name: []const u8, base: u64, len: u64) void {
    if (device_count == max_devices) return;
    devices[device_count] = .{ .segment = 0, .bus = 0, .slot = 0, .func = 0, .vendor = drv.board_vendor, .device = drv.fsHash(name), .class = 0, .subclass = 0, .prog_if = 0, .bars = .{ base, len, 0, 0, 0, 0 } };
    device_count += 1;
}

fn loadOne(d: *const fs.Drive, file: []const u8, name: []const u8) void {
    const img = loader.loadImage(d, file, loader.driver_magic) catch |err| {
        con.printf("Drivers: {s}: {s}\n", .{ name, @errorName(err) });
        return;
    };
    const ids_at = img.field(at_ids);
    if (ids_at == 0 or ids_at >= img.header.end) {
        img.free();
        return;
    }
    const ids: [*]const drv.PciId = @ptrFromInt(img.base() + @as(usize, @intCast(ids_at)));
    const init: drv.Init = @ptrFromInt(img.base() + @as(usize, @intCast(img.header.entry)));
    var used = false;
    if (isa and names(ids, img.header.end - ids_at, drv.probe_vendor)) {
        const none: drv.Device = .{ .segment = 0, .bus = 0, .slot = 0, .func = 0, .vendor = drv.probe_vendor, .device = 0, .class = 0, .subclass = 0, .prog_if = 0, .bars = @splat(0) };
        if (init(&api, &none)) {
            used = true;
            con.printf("Drivers: {s}\n", .{name});
        }
    }
    for (devices[0..device_count], 0..) |*dev, i| {
        if (taken[i] or !matches(ids, img.header.end - ids_at, dev)) continue;
        if (!init(&api, dev)) continue;
        taken[i] = true;
        used = true;
        if (dev.vendor == drv.board_vendor) {
            con.printf("Drivers: {s}\n", .{name});
        } else con.printf("Drivers: {s} for {X:0>4}:{X:0>4}\n", .{ name, dev.vendor, dev.device });
    }
    if (names(ids, img.header.end - ids_at, drv.no_vendor)) {
        if (init(&api, &no_device)) {
            used = true;
            if (!started) con.printf("Drivers: {s}\n", .{name});
        }
        if (used and deviceless_count < deviceless.len and name.len <= 32) {
            const x = &deviceless[deviceless_count];
            x.* = .{ .init = init, .name = undefined, .len = name.len };
            @memcpy(x.name[0..name.len], name);
            deviceless_count += 1;
        }
    }
    if (!used) img.free();
}

// Starts the drivers without a device again, as their settings
// changed, and loads those not loaded yet
pub fn updateDeviceless() void {
    if (!available) return;
    const S = struct {
        var busy = false;
    };
    while (S.busy) yield();
    S.busy = true;
    defer S.busy = false;
    for (deviceless[0..deviceless_count]) |*x| _ = x.init(&api, &no_device);
    const d = fs.bootDrive() orelse return;
    var path: fs.Path = .{};
    path.set(folder);
    var it = fs.openDir(d, &path) catch return;
    defer it.close();
    while (it.next() catch null) |e| {
        const name = e.name();
        if (!std.ascii.endsWithIgnoreCase(name, ".SYS") or isDeviceless(name)) continue;
        var buf: [fs.max_path]u8 = undefined;
        const file = std.fmt.bufPrint(&buf, "{s}\\{s}", .{ folder, name }) catch continue;
        var ids: [32]drv.PciId = undefined;
        const n = peekIds(d, file, &ids);
        if (n > 0 and names(&ids, n * @sizeOf(drv.PciId), drv.no_vendor)) loadOne(d, file, name);
    }
}

fn isDeviceless(name: []const u8) bool {
    for (deviceless[0..deviceless_count]) |*x| {
        if (std.ascii.eqlIgnoreCase(x.name[0..x.len], name)) return true;
    }
    return false;
}

// An entry without a device: probe_vendor, no_vendor
fn names(ids: [*]const drv.PciId, room: u64, vendor: u16) bool {
    const max: usize = @intCast(@min(room / @sizeOf(drv.PciId), 256));
    for (ids[0..max]) |id| {
        if (id.vendor == 0) return false;
        if (id.vendor == vendor) return true;
    }
    return false;
}

fn matches(ids: [*]const drv.PciId, room: u64, dev: *const drv.Device) bool {
    const max: usize = @intCast(@min(room / @sizeOf(drv.PciId), 256));
    for (ids[0..max]) |id| {
        if (id.vendor == 0) return false;
        if (id.vendor == dev.vendor and id.device == dev.device) return true;
        if (id.vendor == drv.any_vendor and id.device == @as(u16, dev.class) << 8 | dev.subclass) return true;
    }
    return false;
}

// THE DRIVER INTERFACE

const api: drv.Api = .{
    .slots = drv.slotsOf(drv.Api),
    .log = log,
    .millis = millis,
    .delay_us = delayUs,
    .alloc_pages = allocPages,
    .free_pages = freePages,
    .map_device = mapDevice,
    .pci_read = pciRead,
    .pci_write = pciWrite,
    .pci_enable = pciEnable,
    .read_file = readFile,
    .register_net = registerNet,
    .register_sound = registerSound,
    .alloc_isa_dma = allocIsaDma,
    .attach_interrupt = attachInterrupt,
    .net_interrupts = netInterrupts,
    .net_promiscuous = netPromiscuous,
    .register_fs = registerFs,
    .now = now,
    .sound_output = soundOutput,
    .register_sound_input = registerSoundInput,
    .board_property = boardProperty,
    .register_gpu = registerGpu,
    .map_memory = mapMemory,
    .yield = yield,
    .file_size = fileSize,
    .firmware_screen = firmwareScreen,
    .display_edid = displayEdid,
    .register_volume = registerVolume,
    .unregister_volume = unregisterVolume,
    .setting = setting,
    .tcp_open = tcpOpen,
    .tcp_send = tcpSend,
    .tcp_receive = tcpReceive,
    .tcp_close = tcpClose,
};

// The PCI device a driver was started for
fn locationOf(dev: *const drv.Device) ?pci.PciDeviceLocation {
    const at = @intFromPtr(dev);
    const first = @intFromPtr(&devices[0]);
    if (at < first or at >= first + device_count * @sizeOf(drv.Device)) return null;
    const i = (at - first) / @sizeOf(drv.Device);
    if (dev.vendor == drv.probe_vendor or dev.vendor == drv.board_vendor) return null;
    return locations[i];
}

// INTERRUPTS
const Attached = struct { handler: drv.InterruptHandler, ctx: ?*anyopaque };
var attached: [8]Attached = undefined;
var attached_count: usize = 0;

fn runAttached(ctx: ?*anyopaque) bool {
    const a: *const Attached = @ptrCast(@alignCast(ctx.?));
    return a.handler(a.ctx);
}

fn attachInterrupt(dev: *const drv.Device, handler: drv.InterruptHandler, ctx: ?*anyopaque) callconv(drv.cc) bool {
    if (!@hasDecl(platform.own_drivers, "attachInterrupt")) return false;
    const loc = locationOf(dev) orelse return false;
    if (attached_count == attached.len) return false;
    const a = &attached[attached_count];
    a.* = .{ .handler = handler, .ctx = ctx };
    if (!platform.own_drivers.attachInterrupt(loc, &runAttached, a)) return false;
    attached_count += 1;
    return true;
}

fn netInterrupts(card: *const drv.NetCard, dev: *const drv.Device, control: drv.NetControl) callconv(drv.cc) bool {
    if (!@hasDecl(platform.own_drivers, "attachInterrupt")) return false;
    const at: NetDevice = if (dev.vendor == drv.board_vendor) .{ .board = dev.bars[0] } else .{ .pci = locationOf(dev) orelse return false };
    for (net_cards[0..net_card_count], 0..) |c, i| {
        if (c != card) continue;
        net_controls[i] = control;
        net_devices[i] = at;
        return true;
    }
    return false;
}

fn netPromiscuous(card: *const drv.NetCard, on: drv.NetPromiscuous) callconv(drv.cc) bool {
    for (net_cards[0..net_card_count], 0..) |c, i| {
        if (c != card) continue;
        net_promiscuous[i] = on;
        return true;
    }
    return false;
}

fn allocIsaDma(count: usize) callconv(drv.cc) ?[*]align(4096) u8 {
    if (comptime isa) {
        if (count == 0 or count > 16) return null;
        const p = platform.memory.allocIsaDma(count) orelse return null;
        @memset(p[0 .. count * 4096], 0);
        return p;
    } else return null;
}

fn log(text: [*]const u8, len: usize) callconv(drv.cc) void {
    con.print(text[0..len]);
}

fn millis() callconv(drv.cc) u64 {
    return platform.clock.millis();
}

// UEFI (file system drivers only): to the next millisecond
fn delayUs(us: u32) callconv(drv.cc) void {
    if (@hasDecl(platform.clock, "delayUs")) return platform.clock.delayUs(us);
    const until = platform.clock.millis() + (us + 999) / 1000;
    while (platform.clock.millis() < until) std.atomic.spinLoopHint();
}

fn allocPages(count: usize) callconv(drv.cc) ?[*]align(4096) u8 {
    if (@hasDecl(platform.memory, "allocDma")) return platform.memory.allocDma(count);
    const p = platform.memory.allocPages(count, false) orelse return null;
    @memset(p[0 .. count * 4096], 0);
    return p;
}

fn freePages(pages: [*]align(4096) u8, count: usize) callconv(drv.cc) void {
    if (@hasDecl(platform.memory, "allocDma")) return platform.memory.freeDma(pages, count);
    platform.memory.freePages(pages, count);
}

fn mapDevice(phys: u64, len: u64) callconv(drv.cc) bool {
    if (!@hasDecl(platform.own_drivers, "mapDevice")) return false;
    return platform.own_drivers.mapDevice(phys, len);
}

fn pciRead(dev: *const drv.Device, offset: u16) callconv(drv.cc) u32 {
    return pci.pciReadConfigDwordInSegment(dev.segment, dev.bus, dev.slot, dev.func, offset);
}

fn pciWrite(dev: *const drv.Device, offset: u16, value: u32) callconv(drv.cc) void {
    pci.pciWriteConfigDwordInSegment(dev.segment, dev.bus, dev.slot, dev.func, offset, value);
}

fn registerGpu(g: *const drv.gpu.Gpu) callconv(drv.cc) bool {
    return gpus.register(g);
}

fn mapMemory(phys: u64, len: u64, kind: u32) callconv(drv.cc) bool {
    if (kind == drv.MapKind.memory and @hasDecl(platform.own_drivers, "mapMemory")) return platform.own_drivers.mapMemory(phys, len);
    return mapDevice(phys, len);
}

fn yield() callconv(drv.cc) void {
    @import("tasks.zig").yield();
}

fn fileSize(name: [*]const u8, len: usize) callconv(drv.cc) i64 {
    const d = fs.bootDrive() orelse return -1;
    var pb: [fs.max_path]u8 = undefined;
    const path = std.fmt.bufPrint(&pb, "{s}\\{s}", .{ folder, name[0..len] }) catch return -1;
    const f = fs.openFile(d, path, .read) catch return -1;
    defer fs.close(f);
    return @intCast(platform.storage.size(f) catch return -1);
}

fn firmwareScreen(out: *drv.gpu.Screen) callconv(drv.cc) bool {
    if (!@hasDecl(platform.graphics, "firmwareScreen")) return false;
    return platform.graphics.firmwareScreen(out);
}

fn displayEdid(out: [*]u8, cap: usize) callconv(drv.cc) usize {
    if (!@hasDecl(platform.graphics, "edid")) return 0;
    const e = platform.graphics.edid();
    const n = @min(e.len, cap);
    @memcpy(out[0..n], e[0..n]);
    return n;
}

// Command register: I/O space (bit 0), memory space (1), bus master (2)
fn pciEnable(dev: *const drv.Device) callconv(drv.cc) void {
    const cmd = pciRead(dev, 0x04);
    pciWrite(dev, 0x04, (cmd & 0xFFFF) | 0x7);
}

fn readFile(name: [*]const u8, len: usize, buf: [*]u8, max: usize) callconv(drv.cc) i64 {
    const d = fs.bootDrive() orelse return -1;
    var pb: [fs.max_path]u8 = undefined;
    const given = name[0..len];
    const whole = std.mem.startsWith(u8, given, "\\");
    const path = if (whole) given else std.fmt.bufPrint(&pb, "{s}\\{s}", .{ folder, given }) catch return -1;
    const f = fs.openFile(d, path, .read) catch return -1;
    defer fs.close(f);
    var got: usize = 0;
    while (got < max) {
        const n = platform.storage.read(f, buf[got..max]) catch return -1;
        if (n == 0) break;
        got += n;
    }
    return @intCast(got);
}

fn boardProperty(dev: *const drv.Device, name: [*]const u8, len: usize, out: [*]u8, cap: usize) callconv(drv.cc) isize {
    if (!board or dev.vendor != drv.board_vendor) return -1;
    const v = platform.own_drivers.boardProperty(dev.bars[0], name[0..len]) orelse return -1;
    const n = @min(v.len, cap);
    @memcpy(out[0..n], v[0..n]);
    return @intCast(v.len);
}

fn registerSound(card: *const drv.SoundCard) callconv(drv.cc) bool {
    if (sound_card != null) return false;
    sound_card = card;
    return true;
}

pub fn registerSoundInput(input: *const drv.SoundInput) callconv(drv.cc) bool {
    if (sound_input_count == sound_inputs.len) return false;
    sound_inputs[sound_input_count] = input;
    sound_input_count += 1;
    return true;
}

fn registerNet(card: *const drv.NetCard) callconv(drv.cc) bool {
    for (net_cards[0..net_card_count]) |c| {
        if (c == card) return true; // the same card again
    }
    if (net_card_count == max_net_cards) return false;
    net_cards[net_card_count] = card;
    net_card_count += 1;
    return true;
}

// FILE SYSTEM DRIVERS
// Loaded when a volume no driver reads turns up, if their IDs
// name its kind (drv.fsId of the name unreadable.zig found) or
// take any (drv.fs_any); then its disk is mounted again. One
// that mounts nothing is unloaded again.

const max_fs_drivers = 8;
const FsDriver = struct {
    img: loader.Image,
    fs: *const drv.Fs,
    file: [16]u8,
    file_len: usize,
};
var fs_drivers: [max_fs_drivers]FsDriver = undefined;
var fs_driver_count: usize = 0;
var registered: ?*const drv.Fs = null; // by the start now running
var unreadable_seen: u64 = 0; // what the last look found
var looking = false;

fn registerFs(t: *const drv.Fs) callconv(drv.cc) bool {
    if (!fsd.loaded.register(t)) return false;
    registered = t;
    return true;
}

pub var volumes_added = false;

fn registerVolume(t: *const drv.Fs, vol: *anyopaque, letter: u8) callconv(drv.cc) bool {
    if (fs.disklessDrive(vol)) |d| {
        if (d.is_gone) fs.restoreDiskless(d, letter);
        return true;
    }
    const v = fsd.loaded.adopt(t, vol) orelse return false;
    if (!platform.storage.addDiskless(.{ .loaded = v }, letter)) return false;
    volumes_added = true;
    if (started) fs.rescanVolumes();
    return true;
}

fn unregisterVolume(vol: *anyopaque) callconv(drv.cc) void {
    const d = fs.disklessDrive(vol) orelse return;
    if (!d.is_gone) fs.removeDiskless(d);
}

fn setting(file: [*]const u8, file_len: usize, name: [*]const u8, len: usize, out: [*]u8, cap: usize) callconv(drv.cc) isize {
    const S = struct {
        var buf: [config.max_size]u8 = undefined;
    };
    var pb: [fs.max_path]u8 = undefined;
    const path = std.fmt.bufPrint(&pb, "\\CONF\\{s}", .{file[0..file_len]}) catch return -1;
    const n = readFile(path.ptr, path.len, &S.buf, S.buf.len);
    if (n < 0) return -1;
    var size: isize = -1;
    var lines = std.mem.splitScalar(u8, S.buf[0..@intCast(n)], '\n');
    while (lines.next()) |raw| switch (config.line(raw)) {
        .setting => |s| if (std.ascii.eqlIgnoreCase(s.name, name[0..len])) {
            const k = @min(s.value.len, cap);
            @memcpy(out[0..k], s.value[0..k]);
            size = @intCast(s.value.len);
        },
        else => {},
    };
    return size;
}

fn tcpOpen(host: [*]const u8, len: usize, port: u16, timeout_ms: u32) callconv(drv.cc) ?*anyopaque {
    return links.open(host[0..len], port, timeout_ms);
}

fn tcpSend(link: *anyopaque, data: [*]const u8, len: usize, timeout_ms: u32) callconv(drv.cc) bool {
    return links.send(@ptrCast(@alignCast(link)), data[0..len], timeout_ms);
}

fn tcpReceive(link: *anyopaque, buf: [*]u8, len: usize, timeout_ms: u32) callconv(drv.cc) isize {
    return @intCast(links.receive(@ptrCast(@alignCast(link)), buf[0..len], timeout_ms) orelse return -1);
}

fn tcpClose(link: *anyopaque) callconv(drv.cc) void {
    @import("../net/net.zig").release(@ptrCast(@alignCast(link)));
}

fn now() callconv(drv.cc) drv.FsTime {
    const t = platform.clock.now() orelse return .{};
    return fsd.loaded.toTime(t);
}

fn soundOutput() callconv(drv.cc) u32 {
    return sound.output_mode;
}

// At startup and in fs.volumesChanged; true if one loaded
pub fn fileSystemsNeeded() bool {
    if (looking) return false;
    looking = true;
    defer looking = false;
    // The kinds of the volumes no driver reads:
    var kinds: [32]u16 = undefined;
    var n: usize = 0;
    var seen: u64 = 0;
    for (fs.drives) |*dr| {
        if (!dr.is_unreadable or n == kinds.len) continue;
        const info = platform.storage.volumeInfo(dr.vol) orelse continue;
        kinds[n] = if (info.fs_name.len == 0) drv.fs_any.device else drv.fsHash(info.fs_name);
        seen = seen *% 31 +% (@intFromPtr(dr.vol) ^ kinds[n]);
        n += 1;
    }
    if (n == 0 or seen == unreadable_seen) return false;
    unreadable_seen = seen;
    const d = fs.bootDrive() orelse return false;
    var path: fs.Path = .{};
    path.set(folder);
    var it = fs.openDir(d, &path) catch return false;
    const first = fs_driver_count;
    while (it.next() catch null) |e| {
        const name = e.name();
        if (!std.ascii.endsWithIgnoreCase(name, ".SYS") or name.len > 16 or isLoaded(name)) continue;
        var buf: [fs.max_path]u8 = undefined;
        const file = std.fmt.bufPrint(&buf, "{s}\\{s}", .{ folder, name }) catch continue;
        if (!wanted(d, file, kinds[0..n])) continue;
        loadFs(d, file, name);
    }
    it.close();
    if (fs_driver_count == first) return false;
    // The disks of those volumes mounted again:
    var done: [32]u32 = undefined;
    var disks: usize = 0;
    for (fs.drives) |*dr| {
        if (!dr.is_unreadable) continue;
        const where = platform.storage.location(dr.vol) orelse continue;
        if (std.mem.indexOfScalar(u32, done[0..disks], where.disk) != null or disks == done.len) continue;
        done[disks] = where.disk;
        disks += 1;
        platform.storage.diskChanged(where.disk);
    }
    fs.rescanVolumes();
    // One that mounted nothing:
    var i = first;
    while (i < fs_driver_count) {
        const f = &fs_drivers[i];
        if (!fsd.loaded.unregister(f.fs)) {
            con.printf("Drivers: {s}\n", .{f.file[0..f.file_len]});
            i += 1;
            continue;
        }
        f.img.free();
        fs_drivers[i] = fs_drivers[fs_driver_count - 1];
        fs_driver_count -= 1;
    }
    return fs_driver_count > first;
}

fn isLoaded(name: []const u8) bool {
    for (fs_drivers[0..fs_driver_count]) |*f| {
        if (std.ascii.eqlIgnoreCase(f.file[0..f.file_len], name)) return true;
    }
    return false;
}

// The first IDs of a driver, read without loading it
fn peekIds(d: *const fs.Drive, file: []const u8, ids: *[32]drv.PciId) usize {
    const f = fs.openFile(d, file, .read) catch return 0;
    defer fs.close(f);
    var header: [at_ids + 8]u8 = undefined;
    fs.readAll(f, &header) catch return 0;
    if (std.mem.readInt(u32, header[0..4], .little) != loader.driver_magic) return 0;
    const at = std.mem.readInt(u64, header[at_ids..][0..8], .little);
    if (at == 0) return 0;
    platform.storage.seek(f, at) catch return 0;
    const got = platform.storage.read(f, std.mem.sliceAsBytes(ids)) catch return 0;
    const n = got / @sizeOf(drv.PciId);
    return for (ids[0..n], 0..) |id, i| {
        if (id.vendor == 0) break i;
    } else n;
}

// Its IDs name a kind of these volumes
fn wanted(d: *const fs.Drive, file: []const u8, kinds: []const u16) bool {
    var ids: [32]drv.PciId = undefined;
    const n = peekIds(d, file, &ids);
    for (ids[0..n]) |id| {
        if (id.vendor != drv.fs_vendor) continue;
        for (kinds) |k| {
            if (id.device == k or id.device == drv.fs_any.device) return true;
        }
    }
    return false;
}

fn loadFs(d: *const fs.Drive, file: []const u8, name: []const u8) void {
    if (fs_driver_count == max_fs_drivers) return;
    const img = loader.loadImage(d, file, loader.driver_magic) catch |err| {
        con.printf("Drivers: {s}: {s}\n", .{ name, @errorName(err) });
        return;
    };
    const init: drv.Init = @ptrFromInt(img.base() + @as(usize, @intCast(img.header.entry)));
    const none: drv.Device = .{ .segment = 0, .bus = 0, .slot = 0, .func = 0, .vendor = drv.fs_vendor, .device = 0, .class = 0, .subclass = 0, .prog_if = 0, .bars = @splat(0) };
    registered = null;
    if (!init(&api, &none) or registered == null) {
        img.free();
        return;
    }
    const f = &fs_drivers[fs_driver_count];
    f.* = .{ .img = img, .fs = registered.?, .file = undefined, .file_len = name.len };
    @memcpy(f.file[0..name.len], name);
    fs_driver_count += 1;
}
