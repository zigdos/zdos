// The driver interface: what zdos_driver_init(api, device) gets
// and what a driver registers. Versioned as the program groups:
// slots first, functions only added at its end.
// Drivers import this as module "drv".
const abi = @import("abi.zig");
pub const gpu = @import("gpu.zig");

pub const cc = abi.cc;

// pub const zdos_file_version = [4]u8{ 1, 2, 0, 0 }; in a
// driver's root file: its header's version; and
// pub const zdos_api_version: u32 = 2; the API it needs (else 1)
comptime {
    if (@hasDecl(@import("root"), "zdos_file_version")) asm (abi.fileVersionAsm(@import("root").zdos_file_version));
    if (@hasDecl(@import("root"), "zdos_api_version")) asm (abi.apiVersionAsm(@import("root").zdos_api_version));
}
pub const slotsOf = abi.slotsOf;

// zdos_driver_ids: the devices a driver
// drives, ending with vendor 0.
// Vendor any_vendor matches a class instead:
// device = class << 8 | subclass.
// probe_vendor: no PCI device (ISA cards,
// BIOS edition only): the start is called
// once with a Device of that vendor, all else
// 0, and looks for its hardware itself.
pub const PciId = extern struct { vendor: u16, device: u16 };
pub const any_vendor = 0xFFFF;
pub const probe_vendor = 0xFFFE;

// board_vendor: a device of the board's chip, not on PCI, by
// ZDOS's name for its kind (boardId); bars[0] is where its
// registers are, bars[1] their length.
pub const board_vendor = 0xFFFC;

pub fn boardId(comptime name: []const u8) PciId {
    return .{ .vendor = board_vendor, .device = fsHash(name) };
}

// no_device: the start is called with this vendor, and looks
// for work itself (in its settings); again after they change.
pub const no_vendor = 0xFFFB;
pub const no_device: PciId = .{ .vendor = no_vendor, .device = 0 };

// The device a driver is started for
pub const Device = extern struct {
    segment: u16,
    bus: u8,
    slot: u8,
    func: u8,
    pad: [3]u8 = .{ 0, 0, 0 },
    vendor: u16,
    device: u16,
    class: u8,
    subclass: u8,
    prog_if: u8,
    pad2: u8 = 0,
    // As the BARs read: memory ones are physical addresses (64-bit
    // ones whole, the next entry then
    // 0), I/O ones ports with bit 0 set
    bars: [6]u64,
};

// A network card a driver registers. Its functions may run on
// any core (the network's own) and must call nothing of the
// interface but millis and delay_us. Polled (ZDOS looks every
// millisecond or two) unless net_interrupts connects its
// interrupts.
pub const NetCard = extern struct {
    ctx: ?*anyopaque = null,
    mac: [6]u8,
    name_len: u8,
    pad: u8 = 0,
    name: [32]u8,
    send: *const fn (ctx: ?*anyopaque, frame: [*]const u8, len: usize) callconv(cc) bool,
    // A received frame into buf: its length, or -1 if none waits
    receive: *const fn (ctx: ?*anyopaque, buf: [*]u8, len: usize) callconv(cc) isize,
    link_up: *const fn (ctx: ?*anyopaque) callconv(cc) bool,
};

// A sound card a driver registers: 16-bit signed stereo samples
// out (ZDOS converts and mixes what programs give). Called
// under the sound lock (not the kernel lock), from sound calls
// of programs and from the task that mixes every 5-10 ms.
pub const SoundCard = extern struct {
    ctx: ?*anyopaque = null,
    name_len: u8,
    pad: [7]u8 = @splat(0),
    name: [32]u8,
    // Output at rate Hz: true if the card plays that rate (else
    // ZDOS tries 48000, 44100, and others, and resamples)
    start: *const fn (ctx: ?*anyopaque, rate: u32) callconv(cc) bool,
    // Up to len bytes into the card's buffer: the bytes taken (0: full)
    write: *const fn (ctx: ?*anyopaque, data: [*]const u8, len: usize) callconv(cc) usize,
    // Bytes written and not yet played. Also where the driver
    // silences what has played, so
    // that a pause in writing is quiet.
    queued: *const fn (ctx: ?*anyopaque) callconv(cc) usize,
    stop: *const fn (ctx: ?*anyopaque) callconv(cc) void,
    // 0-100
    set_volume: *const fn (ctx: ?*anyopaque, percent: u32) callconv(cc) void,
};

// A card that records, one input at a time: 16-bit
// signed stereo samples in. Called under the sound lock.
pub const SoundInput = extern struct {
    ctx: ?*anyopaque = null,
    // Bit 1 << sound_input value for each input the card has
    inputs: u32,
    name_len: u32,
    name: [32]u8,
    // Something is in the input jack (true where the card
    // can't tell); false too once the device is gone
    plugged: *const fn (ctx: ?*anyopaque, kind: u32) callconv(cc) bool,
    // Recording at rate Hz: false if the card can't (then ZDOS
    // asks for 48000, 44100, 32000, 16000, and 8000)
    start: *const fn (ctx: ?*anyopaque, kind: u32, rate: u32) callconv(cc) bool,
    // Up to len recorded bytes into buf: their count (0: none yet)
    read: *const fn (ctx: ?*anyopaque, buf: [*]u8, len: usize) callconv(cc) usize,
    stop: *const fn (ctx: ?*anyopaque) callconv(cc) void,
    // 0-100, while recording
    set_volume: *const fn (ctx: ?*anyopaque, percent: u32) callconv(cc) void,
};

// An interrupt's handler (attach_interrupt): runs with
// interrupts off, on core 0. It may only look at its device and
// quiet it, then say whether the interrupt was the device's
// (wired lines may be shared).
pub const InterruptHandler = *const fn (ctx: ?*anyopaque) callconv(cc) bool;

// What net_interrupts' control(ctx, op) is asked. ack comes
// from the interrupt (or the network's core after its wake-up):
// the card's causes cleared and its interrupts masked, true if
// there were any; rearm unmasks them once ZDOS has taken what
// the card had. Only enable, ack and rearm are asked while the
// network runs; enable only once ZDOS has connected them.
pub const NetIrq = struct {
    pub const enable: u32 = 1;
    pub const ack: u32 = 2;
    pub const rearm: u32 = 3;
    pub const disable: u32 = 4;
};
pub const NetControl = *const fn (ctx: ?*anyopaque, op: u32) callconv(cc) bool;

// What net_promiscuous gives: the card takes every frame from
// then on (a bridge port), true if it can
pub const NetPromiscuous = *const fn (ctx: ?*anyopaque) callconv(cc) bool;

pub const Api = extern struct {
    slots: usize,
    // A line for the screen (startup messages)
    log: *const fn (text: [*]const u8, len: usize) callconv(cc) void,
    millis: *const fn () callconv(cc) u64,
    delay_us: *const fn (us: u32) callconv(cc) void,
    // Pages for rings and buffers the device reaches by DMA: their
    // address is their physical one
    alloc_pages: *const fn (count: usize) callconv(cc) ?[*]align(4096) u8,
    free_pages: *const fn (pages: [*]align(4096) u8, count: usize) callconv(cc) void,
    // The device's registers made reachable (uncached) at
    // their physical address; false if they can't be
    map_device: *const fn (phys: u64, len: u64) callconv(cc) bool,
    pci_read: *const fn (dev: *const Device, offset: u16) callconv(cc) u32,
    pci_write: *const fn (dev: *const Device, offset: u16, value: u32) callconv(cc) void,
    // Memory and I/O decoding and bus mastering on
    pci_enable: *const fn (dev: *const Device) callconv(cc) void,
    // \SYSTEM\DRIVERS\name (firmware for the device) into buf: its
    // length, or -1 if there is no such file
    read_file: *const fn (name: [*]const u8, len: usize, buf: [*]u8, max: usize) callconv(cc) i64,
    // A card for the network: each call adds one (up to 8; card 1
    // is the first one registered, the
    // built-in cards come after them)
    register_net: *const fn (card: *const NetCard) callconv(cc) bool,
    // The sound card programs' samples go to (the first one registered)
    register_sound: *const fn (card: *const SoundCard) callconv(cc) bool,
    // count pages (at most 16) below 16 MiB that don't cross a 64
    // KiB boundary, for ISA DMA (zeroed;
    // BIOS edition); null if there are none
    alloc_isa_dma: *const fn (count: usize) callconv(cc) ?[*]align(4096) u8,
    // The device's interrupt: MSI-X or MSI where it has them,
    // else its wired line (BIOS edition). False if there is none.
    attach_interrupt: *const fn (dev: *const Device, handler: InterruptHandler, ctx: ?*anyopaque) callconv(cc) bool,
    // A registered card's interrupts, connected when the network
    // starts; false if this ZDOS can't (the card stays polled).
    // card.ctx is control's ctx.
    net_interrupts: *const fn (card: *const NetCard, dev: *const Device, control: NetControl) callconv(cc) bool,
    // A registered card's switch to every frame, asked when the
    // card becomes a bridge port; false if this ZDOS can't (the
    // card keeps to its own frames). card.ctx is on's ctx.
    net_promiscuous: *const fn (card: *const NetCard, on: NetPromiscuous) callconv(cc) bool,
    // The table of a file system driver (up to 8 drivers);
    // false if ZDOS takes no more
    register_fs: *const fn (fs: *const Fs) callconv(cc) bool,
    // The clock now, for the times files get
    now: *const fn () callconv(cc) FsTime,
    // SNDOUTPUT=: a sound_output value, asked by sound cards
    // with speakers and headphones (it changes while they play)
    sound_output: *const fn () callconv(cc) u32,
    // A card that records: each call adds one (up to 8)
    register_sound_input: *const fn (input: *const SoundInput) callconv(cc) bool,
    // What the device tree says of a board_vendor device
    // ("phy/NAME": of its PHY), numbers big-endian: the
    // property's whole length, or -1 if there is none
    board_property: *const fn (dev: *const Device, name: [*]const u8, len: usize, out: [*]u8, cap: usize) callconv(cc) isize,
    // A GPU (up to 4)
    register_gpu: *const fn (g: *const gpu.Gpu) callconv(cc) bool,
    // Device memory at its physical address: kind MapKind;
    // false if it can't be reached
    map_memory: *const fn (phys: u64, len: u64, kind: u32) callconv(cc) bool,
    // Other tasks run while a driver waits (not in interrupts)
    yield: *const fn () callconv(cc) void,
    // \SYSTEM\DRIVERS\name, or -1
    file_size: *const fn (name: [*]const u8, len: usize) callconv(cc) i64,
    // The screen as the firmware left it; false without one
    firmware_screen: *const fn (out: *gpu.Screen) callconv(cc) bool,
    // The EDID the firmware read, up to cap bytes; returns
    // its length, 0 if unknown
    display_edid: *const fn (out: [*]u8, cap: usize) callconv(cc) usize,
    // A drive without a disk: fs gets vol, and its
    // mount is never called. Calls may take long, as disks
    // don't wait for them. letter: 'D' to 'Z' if free, or 0.
    register_volume: *const fn (fs: *const Fs, vol: *anyopaque, letter: u8) callconv(cc) bool,
    // The value of name in \CONF\file: up to cap bytes; returns
    // its length, -1 without it. In a driver's start only.
    setting: *const fn (file: [*]const u8, file_len: usize, name: [*]const u8, len: usize, out: [*]u8, cap: usize) callconv(cc) isize,
    // TCP, for drives without a disk. Null: no connection.
    // tcp_send sends all of data; false: lost.
    tcp_open: *const fn (host: [*]const u8, len: usize, port: u16, timeout_ms: u32) callconv(cc) ?*anyopaque,
    tcp_send: *const fn (link: *anyopaque, data: [*]const u8, len: usize, timeout_ms: u32) callconv(cc) bool,
    // Up to len bytes; 0: none in time, -1: lost
    tcp_receive: *const fn (link: *anyopaque, buf: [*]u8, len: usize, timeout_ms: u32) callconv(cc) isize,
    tcp_close: *const fn (link: *anyopaque) callconv(cc) void,
    // Removes the drive; no call for vol runs when it returns.
    // It may be registered again.
    unregister_volume: *const fn (vol: *anyopaque) callconv(cc) void,
};

pub const MapKind = struct {
    pub const registers = 0; // uncached
    pub const memory = 1; // write-combining
};

pub const sound_output = abi.sound_output;
pub const sound_input = abi.sound_input;

// FILE SYSTEMS
// A file system driver names what it reads in zdos_driver_ids:
// fsId("ext2") for each file system, fs_any for any partition
// no other driver takes. ZDOS loads it once such a partition
// is found, and its start registers an Fs table (register_fs).
// Calls come one at a time. Paths are UTF-8 from the root of
// the volume, names between '\' ("\DOCS\A.TXT", "\" the root).
// Results are abi.ErrorCode values, 0 for success.

pub const fs_vendor = 0xFFFD;
pub const fs_any: PciId = .{ .vendor = fs_vendor, .device = 0xFFFF };

pub fn fsId(comptime name: []const u8) PciId {
    return .{ .vendor = fs_vendor, .device = fsHash(name) };
}

// FNV-1a folded to 16 bits, case ignored (0xFFFF is fs_any)
pub fn fsHash(name: []const u8) u16 {
    var h: u32 = 0x811C9DC5;
    for (name) |c| {
        h ^= if (c >= 'A' and c <= 'Z') c + 32 else c;
        h *%= 0x01000193;
    }
    const folded: u16 = @truncate(h ^ h >> 16);
    return if (folded == 0xFFFF) 0xFFFE else folded;
}

// read_dir: no more entries
pub const fs_end: u32 = 0xFFFF_FFFF;

// Seconds since 1970 in clock time (ZDOS has no time zones
// yet) and nanoseconds; nsec unknown_time: not kept
pub const FsTime = extern struct {
    sec: i64 = 0,
    nsec: u32 = unknown_time,
    pad: u32 = 0,
};
pub const unknown_time: u32 = 0xFFFF_FFFF;

// A time as a calendar date (year 0: unknown)
pub const Civil = struct {
    year: u16 = 0,
    month: u8 = 0, // 1-12
    day: u8 = 0,
    hour: u8 = 0,
    minute: u8 = 0,
    second: u8 = 0,
};

// Days since 1970 of a date, and back (Howard Hinnant)
fn daysOf(y0: i64, m: i64, d: i64) i64 {
    const y = if (m <= 2) y0 - 1 else y0;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const doy = @divFloor(153 * (if (m > 2) m - 3 else m + 9) + 2, 5) + d - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

pub fn timeOf(c: Civil) FsTime {
    if (c.year == 0) return .{};
    const days = daysOf(c.year, c.month, c.day);
    return .{ .sec = days * 86400 + @as(i64, c.hour) * 3600 + @as(i64, c.minute) * 60 + c.second, .nsec = 0 };
}

pub fn civilOf(t: FsTime) Civil {
    if (t.nsec == unknown_time) return .{};
    const days = @divFloor(t.sec, 86400);
    const secs = t.sec - days * 86400;
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const m = if (mp < 10) mp + 3 else mp - 9;
    const y = yoe + era * 400 + @as(i64, if (m <= 2) 1 else 0);
    if (y < 1 or y > 65535) return .{};
    return .{
        .year = @intCast(y),
        .month = @intCast(m),
        .day = @intCast(doy - @divFloor(153 * mp + 2, 5) + 1),
        .hour = @intCast(@divFloor(secs, 3600)),
        .minute = @intCast(@mod(@divFloor(secs, 60), 60)),
        .second = @intCast(@mod(secs, 60)),
    };
}

// Where a volume is: sectors of sector_size bytes, lba counting
// from the start of the disk. A driver keeps a copy of it.
pub const FsDevice = extern struct {
    ctx: *const anyopaque,
    read: *const fn (ctx: *const anyopaque, lba: u64, count: usize, buf: [*]u8) callconv(cc) u32,
    write: *const fn (ctx: *const anyopaque, lba: u64, count: usize, data: [*]const u8) callconv(cc) u32,
    // What was written onto the medium; null where it can't be
    flush: ?*const fn (ctx: *const anyopaque) callconv(cc) u32,
    start: u64,
    sectors: u64,
    sector_size: u32,
    flags: u32 = 0, // none yet
};

pub const FsKind = struct {
    pub const file = 0;
    pub const dir = 1;
    pub const symlink = 2;
    pub const other = 3; // device, pipe, socket
};

pub const FsEntryFlag = struct {
    pub const unix = 1; // mode, uid, gid, links, and blocks hold
};

// A file or folder; read_dir and stat fill name if given room
pub const FsEntry = extern struct {
    name: ?[*]u8 = null,
    name_cap: u32 = 0,
    name_len: u32 = 0, // the on-disk spelling
    kind: u8 = FsKind.file,
    attrs: u8 = 0, // read-only, hidden, system, archive (FAT bits)
    pad: u16 = 0,
    flags: u32 = 0, // FsEntryFlag
    mode: u32 = 0, // type and permission bits, as on Unix
    uid: u32 = 0,
    gid: u32 = 0,
    links: u32 = 0,
    size: u64 = 0,
    blocks: u64 = 0, // 512-byte units in use
    id: u64 = 0, // the same for every name of a file (an inode)
    modified: FsTime = .{},
    accessed: FsTime = .{},
    created: FsTime = .{},
    changed: FsTime = .{}, // the last change of the entry
    reserved: [4]u64 = @splat(0),
};

pub const FsVolumeFlag = struct {
    pub const has_serial = 1;
    pub const has_uuid = 2;
    pub const read_only = 4; // read only by nature (ISO 9660)
    pub const not_clean = 8; // read only until checked
    pub const unix_names = 16; // any byte but 0 and '/'; case counts
    pub const owners = 32; // entries have FsEntryFlag.unix
    pub const xattrs = 64;
    pub const links = 128; // hard links
    pub const symlinks = 256;
    pub const away = 512; // its server doesn't answer
};

pub const FsVolumeInfo = extern struct {
    size: u64 = 0, // bytes
    free: u64 = 0,
    block_size: u32 = 0, // 0 if unknown
    flags: u32 = 0, // FsVolumeFlag
    serial: u32 = 0,
    label_len: u32 = 0,
    uuid: [16]u8 = @splat(0),
    label: [64]u8 = @splat(0), // UTF-8
    name: [16]u8 = @splat(0), // "ext2" ..., 0-padded
    reserved: [4]u64 = @splat(0),
};

// Who makes a file or folder: its owner, group, and permission
// bits (0o7777)
pub const FsCreate = extern struct {
    uid: u32,
    gid: u32,
    mode: u32,
    pad: u32 = 0,
};

// What set and fset change: the fields mask names
pub const FsSetBit = struct {
    pub const attrs = 1;
    pub const mode = 2;
    pub const uid = 4;
    pub const gid = 8;
    pub const modified = 16;
    pub const accessed = 32;
    pub const created = 64;
};

pub const FsSet = extern struct {
    mask: u32,
    attrs: u8 = 0,
    pad: [3]u8 = @splat(0),
    mode: u32 = 0, // permission bits (0o7777)
    uid: u32 = 0,
    gid: u32 = 0,
    pad2: u32 = 0,
    modified: FsTime = .{},
    accessed: FsTime = .{},
    created: FsTime = .{},
    reserved: [2]u64 = @splat(0),
};

// Modes of open
pub const FsOpen = struct {
    pub const read = 0; // an existing file, read only
    pub const write = 1; // made, or emptied; read and write
    pub const update = 2; // made if missing, kept; read and write
};

// Flags of set_xattr (none: made or replaced)
pub const FsXattr = struct {
    pub const create = 1; // only if missing
    pub const replace = 2; // only if there
};

// What a file system driver registers. An optional entry may be
// null, which answers not_supported. A call giving a value puts
// its size in got and, with too little room (cap), copies
// nothing, so a caller may ask with cap 0 first. Versioned as
// Api is, with slots first and entries only added at its end.
pub const Fs = extern struct {
    slots: usize,
    // Its state for dev; null if dev holds another file system.
    // reuse: the state mount gave last time for this device and
    // start (null if none); kept, the files open on the volume
    // go on working.
    mount: *const fn (dev: *const FsDevice, reuse: ?*anyopaque) callconv(cc) ?*anyopaque,
    // The state, and every file of it, no longer used
    unmount: *const fn (vol: *anyopaque) callconv(cc) void,
    // The disk was written directly: cached sectors dropped
    forget: *const fn (vol: *anyopaque) callconv(cc) void,
    // Everything written, the volume marked clean (shutdown)
    sync: *const fn (vol: *anyopaque) callconv(cc) u32,
    info: *const fn (vol: *anyopaque, out: *FsVolumeInfo) callconv(cc) void,
    set_label: ?*const fn (vol: *anyopaque, label: [*]const u8, len: usize) callconv(cc) u32,
    stat: *const fn (vol: *anyopaque, path: [*]const u8, len: usize, out: *FsEntry) callconv(cc) u32,
    // A file (FsOpen); create when it is made
    open: *const fn (vol: *anyopaque, path: [*]const u8, len: usize, mode: u32, create: *const FsCreate, out: *?*anyopaque) callconv(cc) u32,
    read: *const fn (file: *anyopaque, at: u64, buf: [*]u8, len: usize, got: *usize) callconv(cc) u32,
    write: ?*const fn (file: *anyopaque, at: u64, data: [*]const u8, len: usize, got: *usize) callconv(cc) u32,
    set_size: ?*const fn (file: *anyopaque, size: u64) callconv(cc) u32,
    commit: ?*const fn (file: *anyopaque) callconv(cc) u32,
    close: *const fn (file: *anyopaque) callconv(cc) u32,
    fstat: *const fn (file: *anyopaque, out: *FsEntry) callconv(cc) u32,
    fset: ?*const fn (file: *anyopaque, set: *const FsSet) callconv(cc) u32,
    open_dir: *const fn (vol: *anyopaque, path: [*]const u8, len: usize, out: *?*anyopaque) callconv(cc) u32,
    // The next entry, or fs_end; "." and ".." left out
    read_dir: *const fn (dir: *anyopaque, out: *FsEntry) callconv(cc) u32,
    close_dir: *const fn (dir: *anyopaque) callconv(cc) void,
    make_dir: ?*const fn (vol: *anyopaque, path: [*]const u8, len: usize, create: *const FsCreate) callconv(cc) u32,
    // A file or an empty folder
    remove: ?*const fn (vol: *anyopaque, path: [*]const u8, len: usize) callconv(cc) u32,
    rename: ?*const fn (vol: *anyopaque, from: [*]const u8, from_len: usize, to: [*]const u8, to_len: usize) callconv(cc) u32,
    set: ?*const fn (vol: *anyopaque, path: [*]const u8, len: usize, set: *const FsSet) callconv(cc) u32,
    // Another name (to) for the file from
    link: ?*const fn (vol: *anyopaque, from: [*]const u8, from_len: usize, to: [*]const u8, to_len: usize) callconv(cc) u32,
    symlink: ?*const fn (vol: *anyopaque, path: [*]const u8, len: usize, target: [*]const u8, target_len: usize, create: *const FsCreate) callconv(cc) u32,
    read_link: ?*const fn (vol: *anyopaque, path: [*]const u8, len: usize, buf: [*]u8, cap: usize, got: *usize) callconv(cc) u32,
    // Extended attributes, named as on Linux ("user.x",
    // "trusted.x", "security.x", "system.posix_acl_access");
    // a missing one: not_found
    get_xattr: ?*const fn (vol: *anyopaque, path: [*]const u8, len: usize, name: [*]const u8, name_len: usize, buf: [*]u8, cap: usize, got: *usize) callconv(cc) u32,
    set_xattr: ?*const fn (vol: *anyopaque, path: [*]const u8, len: usize, name: [*]const u8, name_len: usize, value: [*]const u8, value_len: usize, flags: u32) callconv(cc) u32,
    // The names, each ending with a 0
    list_xattr: ?*const fn (vol: *anyopaque, path: [*]const u8, len: usize, buf: [*]u8, cap: usize, got: *usize) callconv(cc) u32,
    remove_xattr: ?*const fn (vol: *anyopaque, path: [*]const u8, len: usize, name: [*]const u8, name_len: usize) callconv(cc) u32,
};

// The abi.ErrorCode of an error, for results of drivers
pub fn errorCode(err: anyerror) u32 {
    return @intFromEnum(switch (err) {
        error.NotFound => abi.ErrorCode.not_found,
        error.PathNotFound => .path_not_found,
        error.AlreadyExists => .already_exists,
        error.AccessDenied => .access_denied,
        error.WriteProtected => .write_protected,
        error.DiskFull => .disk_full,
        error.TooManyOpen => .too_many_open,
        error.InvalidHandle => .invalid_handle,
        error.OutOfMemory => .out_of_memory,
        error.InvalidName => .invalid_name,
        error.NameTooLong => .name_too_long,
        error.NotSupported => .not_supported,
        error.NotADirectory => .not_a_directory,
        error.IsADirectory => .is_a_directory,
        error.DirNotEmpty => .dir_not_empty,
        error.InvalidArgument => .invalid_argument,
        else => .device_error,
    });
}

// A driver's start: true if it drives the device
pub const Init = *const fn (api: *const Api, dev: *const Device) callconv(cc) bool;
