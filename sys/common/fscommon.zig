// For file system drivers (.SYS) in the shape of fat.zig: platform,
// the names they take from platform.zig of the kernel, and Glue,
// which turns such a driver into a drv.Fs table.
const std = @import("std");
const drv = @import("drv");

pub const platform = struct {
    pub const Error = error{
        NotFound,
        PathNotFound,
        AlreadyExists,
        AccessDenied,
        WriteProtected,
        DiskFull,
        TooManyOpen,
        InvalidHandle,
        OutOfMemory,
        InvalidName,
        NameTooLong,
        DeviceError,
        NotSupported,
        NotADirectory,
        IsADirectory,
        DirNotEmpty,
        InvalidArgument,
    };

    pub const DateTime = struct {
        year: u16,
        month: u8, // 1-12
        day: u8,
        hour: u8,
        minute: u8,
        second: u8,
    };

    pub const no_date: DateTime = .{ .year = 0, .month = 0, .day = 0, .hour = 0, .minute = 0, .second = 0 };

    pub const OpenMode = enum { read, write, update };

    pub const seek_end = std.math.maxInt(u64);
    pub const max_name = 768;

    pub const Attr = struct {
        pub const read_only = 0x01;
        pub const hidden = 0x02;
        pub const system = 0x04;
        pub const archive = 0x20;
    };

    pub const Permissions = struct {
        mode: u16,
        uid: u32,
        gid: u32,
    };

    pub const UnixInfo = struct {
        mode: u16,
        uid: u32,
        gid: u32,
        ino: u64,
        links: u32,
        blocks: u64,
        changed: DateTime = no_date,
    };

    pub const EntryInfo = struct {
        name_buf: [max_name]u8 = undefined,
        name_len: usize = 0,
        is_dir: bool = false,
        attrs: u8 = 0,
        size: u64 = 0,
        modified: DateTime = no_date,
        created: DateTime = no_date,
        accessed: DateTime = no_date,
        unix: ?UnixInfo = null,

        pub fn name(self: *const EntryInfo) []const u8 {
            return self.name_buf[0..self.name_len];
        }
    };

    // The owner and group of what is made next, from the caller
    pub var new_owner: struct { uid: u32 = 0, gid: u32 = 0 } = .{};

    // The interface ZDOS gave (zdos_driver_init)
    pub var api: *const drv.Api = undefined;

    pub const clock = struct {
        pub fn millis() u64 {
            return api.millis();
        }

        pub fn now() ?DateTime {
            const c = drv.civilOf(api.now());
            if (c.year == 0) return null;
            return .{ .year = c.year, .month = c.month, .day = c.day, .hour = c.hour, .minute = c.minute, .second = c.second };
        }
    };
};

fn timeOf(t: platform.DateTime) drv.FsTime {
    return drv.timeOf(.{ .year = t.year, .month = t.month, .day = t.day, .hour = t.hour, .minute = t.minute, .second = t.second });
}

fn dateOf(t: drv.FsTime) platform.DateTime {
    const c = drv.civilOf(t);
    if (c.year == 0) return platform.no_date;
    return .{ .year = c.year, .month = c.month, .day = c.day, .hour = c.hour, .minute = c.minute, .second = c.second };
}

fn code(result: anyerror!void) u32 {
    result catch |err| return drv.errorCode(err);
    return 0;
}

fn str(p: [*]const u8, len: usize) []const u8 {
    return p[0..len];
}

// D: a driver with Device, Volume, File and Dir, mount, forget,
// stat, openFile, read, write, seek, close, fstat, openDir,
// readDir, sizeBytes, freeBytes, fsName and label; the rest
// (makeDir, setMode, notClean ...) where it has them. flags: the
// drv.FsVolumeFlag bits its volumes always have.
pub fn Glue(comptime D: type, comptime flags: u32) type {
    return struct {
        // zdos_driver_init of the driver
        pub fn start(api: *const drv.Api, dev: *const drv.Device) bool {
            if (dev.vendor != drv.fs_vendor or api.slots < drv.slotsOf(drv.Api)) return false;
            platform.api = api;
            return api.register_fs(&table);
        }

        const table: drv.Fs = .{
            .slots = drv.slotsOf(drv.Fs),
            .mount = mount,
            .unmount = unmount,
            .forget = forget,
            .sync = sync,
            .info = info,
            .set_label = if (@hasDecl(D, "setLabel")) setLabel else null,
            .stat = stat,
            .open = open,
            .read = read,
            .write = write,
            .set_size = if (@hasDecl(D, "setSize")) setSize else null,
            .commit = if (@hasDecl(D, "commit")) commit else null,
            .close = close,
            .fstat = fstat,
            .fset = if (@hasDecl(D, "setModifiedOpen")) fset else null,
            .open_dir = openDir,
            .read_dir = readDir,
            .close_dir = closeDir,
            .make_dir = if (@hasDecl(D, "makeDir")) makeDir else null,
            .remove = if (@hasDecl(D, "delete")) remove else null,
            .rename = if (@hasDecl(D, "rename")) rename else null,
            .set = set,
            .link = null,
            .symlink = null,
            .read_link = null,
            .get_xattr = null,
            .set_xattr = null,
            .list_xattr = null,
            .remove_xattr = null,
        };

        // A volume: the device as ZDOS gave it (the driver reads
        // through it) and its state, in pages of its own
        const Vol = struct {
            dev: drv.FsDevice,
            v: D.Volume,
        };
        const vol_pages = (@sizeOf(Vol) + 4095) / 4096;

        var files = [_]D.File{.{}} ** 128;
        var dirs = [_]D.Dir{.{}} ** 64;

        fn volOf(p: *anyopaque) *Vol {
            return @ptrCast(@alignCast(p));
        }

        fn fileOf(p: *anyopaque) *D.File {
            return @ptrCast(@alignCast(p));
        }

        // DEVICE

        fn devRead(ctx: *const anyopaque, lba: u64, count: usize, buf: []u8) platform.Error!void {
            const d: *const drv.FsDevice = @ptrCast(@alignCast(ctx));
            if (d.read(d.ctx, lba, count, buf.ptr) != 0) return error.DeviceError;
        }

        fn devWrite(ctx: *const anyopaque, lba: u64, count: usize, data: []const u8) platform.Error!void {
            const d: *const drv.FsDevice = @ptrCast(@alignCast(ctx));
            if (d.write(d.ctx, lba, count, data.ptr) != 0) return error.DeviceError;
        }

        fn devFlush(ctx: *const anyopaque) platform.Error!void {
            const d: *const drv.FsDevice = @ptrCast(@alignCast(ctx));
            const f = d.flush orelse return;
            if (f(d.ctx) != 0) return error.DeviceError;
        }

        // VOLUMES

        fn mount(dev: *const drv.FsDevice, reuse: ?*anyopaque) callconv(drv.cc) ?*anyopaque {
            if (dev.sector_size != 512) return null;
            const vol: *Vol = if (reuse) |r| volOf(r) else blk: {
                const pages = platform.api.alloc_pages(vol_pages) orelse return null;
                break :blk @ptrCast(pages);
            };
            vol.dev = dev.*;
            const d: D.Device = .{ .ctx = &vol.dev, .read = devRead, .write = devWrite, .flush = if (dev.flush != null) devFlush else null };
            vol.v = D.mount(d, dev.start, dev.sectors) orelse {
                if (reuse == null) platform.api.free_pages(@ptrCast(@alignCast(vol)), vol_pages);
                return null;
            };
            return vol;
        }

        fn unmount(p: *anyopaque) callconv(drv.cc) void {
            const vol = volOf(p);
            D.forget(&vol.dev);
            for (&files) |*f| {
                if (f.in_use and f.v == &vol.v) f.in_use = false;
            }
            for (&dirs) |*d| {
                if (d.in_use and d.v == &vol.v) d.in_use = false;
            }
            platform.api.free_pages(@ptrCast(@alignCast(vol)), vol_pages);
        }

        fn forget(p: *anyopaque) callconv(drv.cc) void {
            D.forget(&volOf(p).dev);
        }

        fn sync(p: *anyopaque) callconv(drv.cc) u32 {
            if (!@hasDecl(D, "sync")) return 0;
            return code(D.sync(&volOf(p).v));
        }

        fn info(p: *anyopaque, out: *drv.FsVolumeInfo) callconv(drv.cc) void {
            const v = &volOf(p).v;
            out.* = .{ .size = D.sizeBytes(v), .free = D.freeBytes(v), .flags = flags };
            if (@hasDecl(D, "blockBytes")) out.block_size = D.blockBytes(v);
            const serial: ?u32 = v.serial;
            if (serial) |s| {
                out.serial = s;
                out.flags |= drv.FsVolumeFlag.has_serial;
            }
            if (@hasDecl(D, "notClean") and D.notClean(v)) out.flags |= drv.FsVolumeFlag.not_clean;
            out.label_len = @intCast(D.label(v, &out.label));
            const name = D.fsName(v);
            @memcpy(out.name[0..name.len], name);
        }

        fn setLabel(p: *anyopaque, text: [*]const u8, len: usize) callconv(drv.cc) u32 {
            return code(D.setLabel(&volOf(p).v, str(text, len)));
        }

        // ENTRIES

        fn fill(e: *const platform.EntryInfo, out: *drv.FsEntry) void {
            const name = out.name;
            const cap = out.name_cap;
            out.* = .{ .name = name, .name_cap = cap };
            if (name) |n| {
                const len = @min(e.name_len, cap);
                @memcpy(n[0..len], e.name_buf[0..len]);
                out.name_len = @intCast(len);
            }
            out.kind = if (e.is_dir) drv.FsKind.dir else drv.FsKind.file;
            out.attrs = e.attrs;
            out.size = e.size;
            out.modified = timeOf(e.modified);
            out.accessed = timeOf(e.accessed);
            out.created = timeOf(e.created);
            if (e.unix) |u| {
                out.flags = drv.FsEntryFlag.unix;
                out.mode = u.mode;
                out.uid = u.uid;
                out.gid = u.gid;
                out.links = u.links;
                out.blocks = u.blocks;
                out.id = u.ino;
                out.changed = timeOf(u.changed);
            }
        }

        fn stat(p: *anyopaque, path: [*]const u8, len: usize, out: *drv.FsEntry) callconv(drv.cc) u32 {
            var e: platform.EntryInfo = .{};
            D.stat(&volOf(p).v, str(path, len), &e) catch |err| return drv.errorCode(err);
            fill(&e, out);
            return 0;
        }

        // Bits other than those the driver gives (0o644, 0o755),
        // set afterward
        fn made(v: *D.Volume, path: []const u8, create: *const drv.FsCreate, usual: u32) void {
            if (!@hasDecl(D, "setMode")) return;
            if (create.mode != usual) D.setMode(v, path, @truncate(create.mode)) catch {};
        }

        fn exists(v: *D.Volume, path: []const u8) bool {
            var e: platform.EntryInfo = .{};
            D.stat(v, path, &e) catch return false;
            return true;
        }

        // FILES

        fn open(p: *anyopaque, path: [*]const u8, len: usize, mode: u32, create: *const drv.FsCreate, out: *?*anyopaque) callconv(drv.cc) u32 {
            const v = &volOf(p).v;
            const how: platform.OpenMode = switch (mode) {
                drv.FsOpen.read => .read,
                drv.FsOpen.write => .write,
                drv.FsOpen.update => .update,
                else => return drv.errorCode(error.InvalidArgument),
            };
            const f = for (&files) |*f| {
                if (!f.in_use) break f;
            } else return drv.errorCode(error.TooManyOpen);
            const name = str(path, len);
            const new = how != .read and create.mode != 0o644 and !exists(v, name);
            platform.new_owner = .{ .uid = create.uid, .gid = create.gid };
            D.openFile(v, name, how, f) catch |err| return drv.errorCode(err);
            if (new) made(v, name, create, 0o644);
            out.* = f;
            return 0;
        }

        fn read(p: *anyopaque, at: u64, buf: [*]u8, len: usize, got: *usize) callconv(drv.cc) u32 {
            const f = fileOf(p);
            D.seek(f, at) catch |err| return drv.errorCode(err);
            got.* = D.read(f, buf[0..len]) catch |err| return drv.errorCode(err);
            return 0;
        }

        fn write(p: *anyopaque, at: u64, data: [*]const u8, len: usize, got: *usize) callconv(drv.cc) u32 {
            const f = fileOf(p);
            D.seek(f, at) catch |err| return drv.errorCode(err);
            got.* = D.write(f, data[0..len]) catch |err| return drv.errorCode(err);
            return 0;
        }

        fn setSize(p: *anyopaque, size: u64) callconv(drv.cc) u32 {
            return code(D.setSize(fileOf(p), size));
        }

        fn commit(p: *anyopaque) callconv(drv.cc) u32 {
            return code(D.commit(fileOf(p)));
        }

        fn close(p: *anyopaque) callconv(drv.cc) u32 {
            const f = fileOf(p);
            if (!f.in_use) return 0;
            return code(D.close(f));
        }

        fn fstat(p: *anyopaque, out: *drv.FsEntry) callconv(drv.cc) u32 {
            var e: platform.EntryInfo = .{};
            D.fstat(fileOf(p), &e) catch |err| return drv.errorCode(err);
            fill(&e, out);
            return 0;
        }

        fn fset(p: *anyopaque, s: *const drv.FsSet) callconv(drv.cc) u32 {
            if (s.mask != drv.FsSetBit.modified) return drv.errorCode(error.NotSupported);
            return code(D.setModifiedOpen(fileOf(p), dateOf(s.modified)));
        }

        // FOLDERS

        fn openDir(p: *anyopaque, path: [*]const u8, len: usize, out: *?*anyopaque) callconv(drv.cc) u32 {
            const d = for (&dirs) |*d| {
                if (!d.in_use) break d;
            } else return drv.errorCode(error.TooManyOpen);
            D.openDir(&volOf(p).v, str(path, len), d) catch |err| return drv.errorCode(err);
            out.* = d;
            return 0;
        }

        fn readDir(p: *anyopaque, out: *drv.FsEntry) callconv(drv.cc) u32 {
            var e: platform.EntryInfo = .{};
            const more = D.readDir(@ptrCast(@alignCast(p)), &e) catch |err| return drv.errorCode(err);
            if (!more) return drv.fs_end;
            fill(&e, out);
            return 0;
        }

        fn closeDir(p: *anyopaque) callconv(drv.cc) void {
            const d: *D.Dir = @ptrCast(@alignCast(p));
            d.in_use = false;
        }

        fn makeDir(p: *anyopaque, path: [*]const u8, len: usize, create: *const drv.FsCreate) callconv(drv.cc) u32 {
            const v = &volOf(p).v;
            platform.new_owner = .{ .uid = create.uid, .gid = create.gid };
            D.makeDir(v, str(path, len)) catch |err| return drv.errorCode(err);
            made(v, str(path, len), create, 0o755);
            return 0;
        }

        fn remove(p: *anyopaque, path: [*]const u8, len: usize) callconv(drv.cc) u32 {
            return code(D.delete(&volOf(p).v, str(path, len)));
        }

        fn rename(p: *anyopaque, from: [*]const u8, from_len: usize, to: [*]const u8, to_len: usize) callconv(drv.cc) u32 {
            return code(D.rename(&volOf(p).v, str(from, from_len), str(to, to_len)));
        }

        // What the driver has of attributes, mode, owner, and time
        fn set(p: *anyopaque, path: [*]const u8, len: usize, s: *const drv.FsSet) callconv(drv.cc) u32 {
            const v = &volOf(p).v;
            const name = str(path, len);
            const B = drv.FsSetBit;
            var can: u32 = 0;
            if (@hasDecl(D, "setAttributes")) can |= B.attrs;
            if (@hasDecl(D, "setMode")) can |= B.mode;
            if (@hasDecl(D, "setOwner")) can |= B.uid | B.gid;
            if (@hasDecl(D, "setModified")) can |= B.modified;
            if (s.mask & ~can != 0) return drv.errorCode(error.NotSupported);
            if (@hasDecl(D, "setAttributes") and s.mask & B.attrs != 0) D.setAttributes(v, name, s.attrs) catch |err| return drv.errorCode(err);
            if (@hasDecl(D, "setMode") and s.mask & B.mode != 0) D.setMode(v, name, @truncate(s.mode)) catch |err| return drv.errorCode(err);
            if (@hasDecl(D, "setOwner") and s.mask & (B.uid | B.gid) != 0) {
                const uid: ?u32 = if (s.mask & B.uid != 0) s.uid else null;
                const gid: ?u32 = if (s.mask & B.gid != 0) s.gid else null;
                D.setOwner(v, name, uid, gid) catch |err| return drv.errorCode(err);
            }
            if (@hasDecl(D, "setModified") and s.mask & B.modified != 0) D.setModified(v, name, dateOf(s.modified)) catch |err| return drv.errorCode(err);
            return 0;
        }
    };
}
