// The file systems of .SYS drivers (drv.Fs tables), as one
// driver for filesystems.zig. Each volume has a mount slot: a
// rescan of its disk mounts it again into that slot, so files
// open on it go on working, as on the built-in drivers.
const std = @import("std");
const platform = @import("../platform.zig");
const drv = @import("../kernel/drv.zig");
const abi = @import("../kernel/abi.zig");
const tasks = @import("../kernel/tasks.zig");

const Error = platform.Error;
const sector_size = 512;

pub const Device = struct {
    ctx: *const anyopaque,
    read: *const fn (ctx: *const anyopaque, lba: u64, count: usize, buf: []u8) Error!void,
    write: *const fn (ctx: *const anyopaque, lba: u64, count: usize, data: []const u8) Error!void,
    flush: ?*const fn (ctx: *const anyopaque) Error!void = null,
};

pub const Volume = struct {
    dev: Device,
    start: u64,
    total_sectors: u64,
    serial: ?u32 = null,
    generation: u32 = 0,
    mount: u8,
    seq: u32, // that of its slot when mounted
    flags: u32, // drv.FsVolumeFlag
    diskless: bool = false,
    size: u64,
    block_size: u32,
    name_buf: [16]u8,
    name_len: u8,
};

pub const File = struct {
    in_use: bool = false,
    v: *Volume = undefined,
    handle: *anyopaque = undefined,
    pos: u64 = 0,
    writable: bool = false,
    gen: u32 = 0, // generation of the volume when opened
    id: u64 = 0,
};

pub const Dir = struct {
    in_use: bool = false,
    v: *Volume = undefined,
    handle: *anyopaque = undefined,
    gen: u32 = 0,
};

// REGISTERED DRIVERS

const max_drivers = 8;
var drivers: [max_drivers]*const drv.Fs = undefined;
var driver_count: usize = 0;

pub fn register(fs: *const drv.Fs) bool {
    if (fs.slots < drv.slotsOf(drv.Fs)) return false;
    for (drivers[0..driver_count]) |d| {
        if (d == fs) return true;
    }
    if (driver_count == max_drivers) return false;
    drivers[driver_count] = fs;
    driver_count += 1;
    return true;
}

// Taken out again, unless a volume of it is mounted
pub fn unregister(fs: *const drv.Fs) bool {
    for (&mounts) |*m| {
        if (m.used and m.fs == fs) return false;
    }
    for (drivers[0..driver_count], 0..) |d, i| {
        if (d != fs) continue;
        drivers[i] = drivers[driver_count - 1];
        driver_count -= 1;
        return true;
    }
    return true;
}

// MOUNTS

const Io = struct {
    ctx: *const anyopaque,
    read: *const fn (ctx: *const anyopaque, lba: u64, count: usize, buf: []u8) Error!void,
    write: *const fn (ctx: *const anyopaque, lba: u64, count: usize, data: []const u8) Error!void,
    flush: ?*const fn (ctx: *const anyopaque) Error!void,
};

// A slot stays with its volume until the partition holds
// another file system of the drivers; with all of them taken,
// a new volume can't be mounted.
const Mount = struct {
    used: bool = false,
    fs: *const drv.Fs = undefined,
    io: Io = undefined, // FsDevice of the driver points here
    handle: *anyopaque = undefined,
    start: u64 = 0,
    seq: u32 = 0, // raised when the slot gets another volume
    diskless: bool = false,
    retired: bool = false,

    // Around each call of the driver
    fn enter(m: *const Mount) Error!Call {
        const seq = m.seq;
        const call: Call = .{ .diskless = m.diskless, .away = m.diskless and try tasks.enterDiskless() };
        // It may have been removed meanwhile:
        if (!m.retired and m.seq == seq) return call;
        call.leave();
        return error.DeviceError;
    }
};

const Call = struct {
    diskless: bool,
    away: bool,

    fn leave(c: Call) void {
        if (c.diskless) tasks.leaveDiskless(c.away);
    }
};

var mounts = [_]Mount{.{}} ** 64;

pub fn mount(dev: Device, start: u64, sectors: u64) ?Volume {
    for (drivers[0..driver_count]) |fs| {
        const i = slotFor(fs, dev.ctx, start) orelse continue;
        const m = &mounts[i];
        const reuse: ?*anyopaque = if (m.used) m.handle else null;
        m.io = .{ .ctx = dev.ctx, .read = dev.read, .write = dev.write, .flush = dev.flush };
        const d: drv.FsDevice = .{
            .ctx = &m.io,
            .read = ioRead,
            .write = ioWrite,
            .flush = if (dev.flush != null) ioFlush else null,
            .start = start,
            .sectors = sectors,
            .sector_size = sector_size,
        };
        const h = fs.mount(&d, reuse) orelse {
            // Was this file system, isn't any more:
            if (m.used) release(m);
            continue;
        };
        if (reuse) |r| {
            if (r != h) fs.unmount(r);
        } else {
            m.used = true;
            m.fs = fs;
            m.start = start;
            m.seq +%= 1;
        }
        m.handle = h;
        return volumeOf(i, dev, start, sectors);
    }
    return null;
}

fn volumeOf(i: usize, dev: Device, start: u64, sectors: u64) Volume {
    const m = &mounts[i];
    var vi: drv.FsVolumeInfo = .{};
    m.fs.info(m.handle, &vi);
    return .{
        .dev = dev,
        .start = start,
        .total_sectors = sectors,
        .serial = if (vi.flags & drv.FsVolumeFlag.has_serial != 0) vi.serial else null,
        .mount = @intCast(i),
        .seq = m.seq,
        .flags = vi.flags,
        .size = vi.size,
        .block_size = vi.block_size,
        .name_buf = vi.name,
        .name_len = @intCast(std.mem.indexOfScalar(u8, &vi.name, 0) orelse vi.name.len),
    };
}

// A volume without a disk (register_volume)
pub fn adopt(fs: *const drv.Fs, handle: *anyopaque) ?Volume {
    if (fs.slots < drv.slotsOf(drv.Fs)) return null;
    const i = for (&mounts, 0..) |*m, i| {
        if (!m.used) break i;
    } else return null;
    const m = &mounts[i];
    m.* = .{ .used = true, .fs = fs, .handle = handle, .diskless = true, .seq = m.seq +% 1, .io = .{ .ctx = handle, .read = noRead, .write = noWrite, .flush = null } };
    var v = volumeOf(i, .{ .ctx = handle, .read = noRead, .write = noWrite }, 0, 0);
    v.diskless = true;
    return v;
}

pub fn handleOf(v: *const Volume) *const anyopaque {
    return mounts[v.mount].handle;
}

// Fails from here on; waits for a call that still runs
pub fn retire(v: *Volume) void {
    const m = &mounts[v.mount];
    m.retired = true;
    v.generation +%= 1;
    const away = tasks.enterDiskless() catch return;
    tasks.leaveDiskless(away);
}

pub fn restore(v: *Volume) void {
    const m = &mounts[v.mount];
    m.seq +%= 1;
    v.seq = m.seq;
    v.generation +%= 1;
    m.retired = false;
}

fn noRead(_: *const anyopaque, _: u64, _: usize, _: []u8) Error!void {
    return error.DeviceError;
}

fn noWrite(_: *const anyopaque, _: u64, _: usize, _: []const u8) Error!void {
    return error.DeviceError;
}

// The slot of this driver for the volume, else a free one
fn slotFor(fs: *const drv.Fs, ctx: *const anyopaque, start: u64) ?usize {
    for (&mounts, 0..) |*m, i| {
        if (m.used and m.fs == fs and m.io.ctx == ctx and m.start == start) return i;
    }
    for (&mounts, 0..) |*m, i| {
        if (!m.used) return i;
    }
    return null;
}

fn release(m: *Mount) void {
    m.fs.unmount(m.handle);
    m.used = false;
    m.seq +%= 1;
}

// Its slot, if the slot still holds it
fn mountOf(v: *const Volume) Error!*Mount {
    const m = &mounts[v.mount];
    if (!m.used or m.retired or m.seq != v.seq) return error.DeviceError;
    return m;
}

pub fn forget(ctx: *const anyopaque) void {
    for (&mounts) |*m| {
        if (m.used and m.io.ctx == ctx) m.fs.forget(m.handle);
    }
}

fn ioRead(ctx: *const anyopaque, lba: u64, count: usize, buf: [*]u8) callconv(drv.cc) u32 {
    const io: *const Io = @ptrCast(@alignCast(ctx));
    io.read(io.ctx, lba, count, buf[0 .. count * sector_size]) catch |err| return drv.errorCode(err);
    return 0;
}

fn ioWrite(ctx: *const anyopaque, lba: u64, count: usize, data: [*]const u8) callconv(drv.cc) u32 {
    const io: *const Io = @ptrCast(@alignCast(ctx));
    io.write(io.ctx, lba, count, data[0 .. count * sector_size]) catch |err| return drv.errorCode(err);
    return 0;
}

fn ioFlush(ctx: *const anyopaque) callconv(drv.cc) u32 {
    const io: *const Io = @ptrCast(@alignCast(ctx));
    if (io.flush) |f| f(io.ctx) catch |err| return drv.errorCode(err);
    return 0;
}

// RESULTS AND TIMES

fn check(code: u32) Error!void {
    if (code == 0) return;
    return switch (@as(abi.ErrorCode, @enumFromInt(code))) {
        .not_found => error.NotFound,
        .path_not_found => error.PathNotFound,
        .already_exists => error.AlreadyExists,
        .access_denied => error.AccessDenied,
        .write_protected => error.WriteProtected,
        .disk_full => error.DiskFull,
        .too_many_open => error.TooManyOpen,
        .invalid_handle => error.InvalidHandle,
        .out_of_memory => error.OutOfMemory,
        .invalid_name => error.InvalidName,
        .name_too_long => error.NameTooLong,
        .not_supported => error.NotSupported,
        .not_a_directory => error.NotADirectory,
        .is_a_directory => error.IsADirectory,
        .dir_not_empty => error.DirNotEmpty,
        .invalid_argument => error.InvalidArgument,
        else => error.DeviceError,
    };
}

pub fn toTime(t: platform.DateTime) drv.FsTime {
    return drv.timeOf(.{ .year = t.year, .month = t.month, .day = t.day, .hour = t.hour, .minute = t.minute, .second = t.second });
}

pub fn fromTime(t: drv.FsTime) platform.DateTime {
    const c = drv.civilOf(t);
    if (c.year == 0) return platform.no_date;
    return .{ .year = c.year, .month = c.month, .day = c.day, .hour = c.hour, .minute = c.minute, .second = c.second };
}

fn fill(e: *const drv.FsEntry, out: *platform.EntryInfo) void {
    out.name_len = e.name_len;
    out.is_dir = e.kind == drv.FsKind.dir;
    out.attrs = e.attrs;
    out.size = e.size;
    out.modified = fromTime(e.modified);
    out.created = fromTime(e.created);
    out.accessed = fromTime(e.accessed);
    out.unix = if (e.flags & drv.FsEntryFlag.unix == 0) null else .{
        .mode = @truncate(e.mode),
        .uid = e.uid,
        .gid = e.gid,
        .ino = e.id,
        .links = e.links,
        .blocks = e.blocks,
        .changed = fromTime(e.changed),
    };
}

fn entryFor(out: *platform.EntryInfo) drv.FsEntry {
    return .{ .name = &out.name_buf, .name_cap = out.name_buf.len };
}

// Owner of a new entry (from perm.setCreator) and its bits
fn creator(mode: u32) drv.FsCreate {
    return .{ .uid = platform.new_owner.uid, .gid = platform.new_owner.gid, .mode = mode };
}

// VOLUMES

pub fn unixNames(v: *const Volume) bool {
    return v.flags & drv.FsVolumeFlag.unix_names != 0;
}

pub fn notClean(v: *const Volume) bool {
    return v.flags & drv.FsVolumeFlag.not_clean != 0;
}

pub fn sync(v: *Volume) Error!void {
    const m = try mountOf(v);
    const call = try m.enter();
    defer call.leave();
    return check(m.fs.sync(m.handle));
}

fn volumeInfo(v: *const Volume) ?drv.FsVolumeInfo {
    const m = mountOf(v) catch return null;
    const c = m.enter() catch return null;
    defer c.leave();
    var i: drv.FsVolumeInfo = .{};
    m.fs.info(m.handle, &i);
    return i;
}

// Without a disk: as the driver knows by now
pub fn sizeBytes(v: *const Volume) u64 {
    if (v.diskless) if (volumeInfo(v)) |i| return i.size;
    return v.size;
}

pub fn freeBytes(v: *Volume) u64 {
    return if (volumeInfo(v)) |i| i.free else 0;
}

pub fn blockBytes(v: *const Volume) u32 {
    if (v.diskless) if (volumeInfo(v)) |i| return i.block_size;
    return v.block_size;
}

pub fn isAway(v: *const Volume) bool {
    if (!v.diskless) return false;
    const i = volumeInfo(v) orelse return true;
    return i.flags & drv.FsVolumeFlag.away != 0;
}

pub fn fsName(v: *const Volume) []const u8 {
    return v.name_buf[0..v.name_len];
}

pub fn label(v: *Volume, out: []u8) usize {
    const i = volumeInfo(v) orelse return 0;
    const n = @min(i.label_len, i.label.len, out.len);
    @memcpy(out[0..n], i.label[0..n]);
    return n;
}

pub fn setLabel(v: *Volume, new_label: []const u8) Error!void {
    const m = try mountOf(v);
    const f = m.fs.set_label orelse return error.NotSupported;
    const call = try m.enter();
    defer call.leave();
    return check(f(m.handle, new_label.ptr, new_label.len));
}

pub fn stat(v: *Volume, path: []const u8, out: *platform.EntryInfo) Error!void {
    const m = try mountOf(v);
    const call = try m.enter();
    defer call.leave();
    var e = entryFor(out);
    try check(m.fs.stat(m.handle, path.ptr, path.len, &e));
    fill(&e, out);
}

pub fn makeDir(v: *Volume, path: []const u8) Error!void {
    const m = try mountOf(v);
    const f = m.fs.make_dir orelse return error.NotSupported;
    const c = creator(0o755);
    const call = try m.enter();
    defer call.leave();
    return check(f(m.handle, path.ptr, path.len, &c));
}

pub fn delete(v: *Volume, path: []const u8) Error!void {
    const m = try mountOf(v);
    const f = m.fs.remove orelse return error.NotSupported;
    const call = try m.enter();
    defer call.leave();
    return check(f(m.handle, path.ptr, path.len));
}

pub fn rename(v: *Volume, from: []const u8, to: []const u8) Error!void {
    const m = try mountOf(v);
    const f = m.fs.rename orelse return error.NotSupported;
    const call = try m.enter();
    defer call.leave();
    return check(f(m.handle, from.ptr, from.len, to.ptr, to.len));
}

fn set(v: *Volume, path: []const u8, s: *const drv.FsSet) Error!void {
    const m = try mountOf(v);
    const f = m.fs.set orelse return error.NotSupported;
    const call = try m.enter();
    defer call.leave();
    return check(f(m.handle, path.ptr, path.len, s));
}

pub fn setAttributes(v: *Volume, path: []const u8, attrs: u8) Error!void {
    return set(v, path, &.{ .mask = drv.FsSetBit.attrs, .attrs = attrs });
}

pub fn setModified(v: *Volume, path: []const u8, when: platform.DateTime) Error!void {
    return set(v, path, &.{ .mask = drv.FsSetBit.modified, .modified = toTime(when) });
}

pub fn setMode(v: *Volume, path: []const u8, mode: u16) Error!void {
    return set(v, path, &.{ .mask = drv.FsSetBit.mode, .mode = mode });
}

pub fn setOwner(v: *Volume, path: []const u8, uid: ?u32, gid: ?u32) Error!void {
    var s: drv.FsSet = .{ .mask = 0 };
    if (uid) |u| {
        s.mask |= drv.FsSetBit.uid;
        s.uid = u;
    }
    if (gid) |g| {
        s.mask |= drv.FsSetBit.gid;
        s.gid = g;
    }
    return set(v, path, &s);
}

pub fn permissions(v: *Volume, path: []const u8) Error!platform.Permissions {
    const m = try mountOf(v);
    const call = try m.enter();
    defer call.leave();
    var e: drv.FsEntry = .{};
    try check(m.fs.stat(m.handle, path.ptr, path.len, &e));
    if (e.flags & drv.FsEntryFlag.unix == 0) return error.NotSupported;
    return .{ .mode = @truncate(e.mode), .uid = e.uid, .gid = e.gid };
}

// FILES

// A handle of an earlier disk (the disk changed): refused
fn current(f: *const File) Error!*Mount {
    if (f.gen != f.v.generation) return error.InvalidHandle;
    return mountOf(f.v);
}

// It may have been closed while its task waited to enter
fn enterFile(f: *const File, m: *const Mount) Error!Call {
    const call = try m.enter();
    if (f.in_use) return call;
    call.leave();
    return error.InvalidHandle;
}

pub fn openFile(v: *Volume, path: []const u8, mode: platform.OpenMode, f: *File) Error!void {
    const m = try mountOf(v);
    const c = creator(0o644);
    const how: u32 = switch (mode) {
        .read => drv.FsOpen.read,
        .write => drv.FsOpen.write,
        .update => drv.FsOpen.update,
    };
    f.* = .{ .in_use = true, .v = v }; // the slot is taken
    const call = try m.enter();
    defer call.leave();
    var h: ?*anyopaque = null;
    try check(m.fs.open(m.handle, path.ptr, path.len, how, &c, &h));
    f.* = .{ .in_use = true, .v = v, .handle = h.?, .writable = mode != .read, .gen = v.generation };
    var e: drv.FsEntry = .{};
    if (m.fs.fstat(f.handle, &e) == 0) {
        f.id = e.id;
    }
    if (f.id == 0) f.id = @intFromPtr(f.handle);
}

pub fn read(f: *File, buf: []u8) Error!usize {
    const m = try current(f);
    const call = try enterFile(f, m);
    defer call.leave();
    var got: usize = 0;
    try check(m.fs.read(f.handle, f.pos, buf.ptr, buf.len, &got));
    f.pos += got;
    return got;
}

pub fn write(f: *File, data: []const u8) Error!usize {
    const m = try current(f);
    const w = m.fs.write orelse return error.NotSupported;
    const call = try enterFile(f, m);
    defer call.leave();
    var got: usize = 0;
    try check(w(f.handle, f.pos, data.ptr, data.len, &got));
    f.pos += got;
    return got;
}

pub fn seek(f: *File, pos: u64) Error!void {
    f.pos = if (pos == platform.seek_end) try fileSize(f) else pos;
}

// From the driver: another handle may have changed it.
pub fn fileSize(f: *File) Error!u64 {
    const m = try current(f);
    const call = try enterFile(f, m);
    defer call.leave();
    var e: drv.FsEntry = .{};
    try check(m.fs.fstat(f.handle, &e));
    return e.size;
}

pub fn setSize(f: *File, new_size: u64) Error!void {
    const m = try current(f);
    const s = m.fs.set_size orelse return error.NotSupported;
    const call = try enterFile(f, m);
    defer call.leave();
    try check(s(f.handle, new_size));
}

pub fn fstat(f: *File, out: *platform.EntryInfo) Error!void {
    const m = try current(f);
    const call = try enterFile(f, m);
    defer call.leave();
    var e = entryFor(out);
    try check(m.fs.fstat(f.handle, &e));
    fill(&e, out);
}

pub fn setModifiedOpen(f: *File, when: platform.DateTime) Error!void {
    const m = try current(f);
    const s = m.fs.fset orelse return error.NotSupported;
    const call = try enterFile(f, m);
    defer call.leave();
    return check(s(f.handle, &.{ .mask = drv.FsSetBit.modified, .modified = toTime(when) }));
}

pub fn commit(f: *File) Error!void {
    const m = try current(f);
    const c = m.fs.commit orelse return;
    const call = try enterFile(f, m);
    defer call.leave();
    return check(c(f.handle));
}

// Also for a handle of an earlier disk: the driver frees it
pub fn close(f: *File) Error!void {
    defer f.in_use = false;
    if (f.v.diskless and f.gen != f.v.generation) return;
    const m = mountOf(f.v) catch return;
    const call = try enterFile(f, m);
    defer call.leave();
    return check(m.fs.close(f.handle));
}

// FOLDERS

pub fn openDir(v: *Volume, path: []const u8, d: *Dir) Error!void {
    const m = try mountOf(v);
    d.* = .{ .in_use = true, .v = v };
    const call = try m.enter();
    defer call.leave();
    var h: ?*anyopaque = null;
    try check(m.fs.open_dir(m.handle, path.ptr, path.len, &h));
    d.* = .{ .in_use = true, .v = v, .handle = h.?, .gen = v.generation };
}

pub fn readDir(d: *Dir, out: *platform.EntryInfo) Error!bool {
    if (d.gen != d.v.generation) return error.InvalidHandle;
    const m = try mountOf(d.v);
    const call = try m.enter();
    defer call.leave();
    if (!d.in_use) return error.InvalidHandle;
    var e = entryFor(out);
    const code = m.fs.read_dir(d.handle, &e);
    if (code == drv.fs_end) return false;
    try check(code);
    fill(&e, out);
    return true;
}

pub fn closeDir(d: *Dir) void {
    if (!d.in_use) return;
    defer d.in_use = false;
    if (d.v.diskless and d.gen != d.v.generation) return;
    const m = mountOf(d.v) catch return;
    const call = m.enter() catch return;
    defer call.leave();
    m.fs.close_dir(d.handle);
}
