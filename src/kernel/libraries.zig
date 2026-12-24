// .ZDL libraries, loaded by name: NAME.ZDL in the program's
// folder, else \LIBS\NAME.ZDL on the boot drive (never the
// current folder, so a library put there can't slip in);
// or by path, found again by that path only.
// A shared one is loaded once per file and counted, others
// are copied per program. Each copy's record follows its
// image in the same pages: shared ones are in one list, and
// a program holds them through its own list of holds.
const std = @import("std");
const platform = @import("../platform.zig");
const abi = @import("abi.zig");
const fs = @import("fs.zig");
const loader = @import("loader.zig");
const api = @import("api.zig");
const tasks = @import("tasks.zig");

pub const max_name = 8;

// Header fields after loader.Header (byte offsets in the image)
const at_flags = 64;
const at_init = 72;
const flag_shared = 1;

const Init = *const fn (start: *const abi.Start) callconv(abi.cc) bool;

// After its image; its path follows it
const Record = struct {
    name: [max_name]u8,
    name_len: usize,
    path_len: usize, // "C:\LIBS\ZCRYPT.ZDL"
    shared: bool,
    image: loader.Image,
    table: *const anyopaque,
    users: u32, // programs holding it (one, unless shared)
    // The shared list, or the private copies of a program:
    next: ?*Record = null,
    prev: ?*Record = null, // in the shared list only

    fn path(self: *Record) []u8 {
        const at: [*]u8 = @ptrCast(self);
        return (at + @sizeOf(Record))[0..self.path_len];
    }

    fn named(self: *const Record, name: []const u8) bool {
        return self.name_len > 0 and std.mem.eql(u8, self.name[0..self.name_len], name);
    }

    fn isAt(self: *Record, full: []const u8) bool {
        return std.ascii.eqlIgnoreCase(self.path(), full);
    }

    // "ZCRYPT.ZDL", for messages:
    fn label(self: *Record) []const u8 {
        return std.fs.path.basenameWindows(self.path());
    }
};

// The shared libraries loaded (under the kernel lock, which
// is a mutex: walks stay preemptible)
var shared_list: ?*Record = null;

// A hold of a program on a shared library
const Hold = struct {
    lib: *Record,
    next: ?*Hold,
};

// A program's libraries, released when it ends
pub const Held = struct {
    shared: ?*Hold = null,
    private: ?*Record = null,

    fn find(self: *const Held, name: []const u8) ?*Record {
        var h = self.shared;
        while (h) |x| : (h = x.next) {
            if (x.lib.named(name)) return x.lib;
        }
        var r = self.private;
        while (r) |l| : (r = l.next) {
            if (l.named(name)) return l;
        }
        return null;
    }

    fn findAt(self: *const Held, full: []const u8) ?*Record {
        var h = self.shared;
        while (h) |x| : (h = x.next) {
            if (x.lib.isAt(full)) return x.lib;
        }
        var r = self.private;
        while (r) |l| : (r = l.next) {
            if (l.isAt(full)) return l;
        }
        return null;
    }

    fn hold(self: *Held, l: *Record, h: *Hold) void {
        h.* = .{ .lib = l, .next = self.shared };
        self.shared = h;
    }
};

pub const Error = error{BadName} || loader.LoadError;

fn newHold() Error!*Hold {
    const mem = platform.memory.alloc(@sizeOf(Hold)) orelse return error.NoMemory;
    return @ptrCast(mem);
}

fn freeHold(h: *Hold) void {
    platform.memory.free(@ptrCast(@alignCast(h)));
}

// The library's export table for program p (holding it until p ends)
pub fn load(p: *api.Program, name_in: []const u8) Error!*const anyopaque {
    var name_buf: [max_name]u8 = undefined;
    const name = try upper(name_in, &name_buf);
    if (p.libraries.find(name)) |l| return l.table;

    // The program's folder, then the boot drive's \LIBS
    var own_buf: [fs.max_path + 2]u8 = undefined;
    const own: ?[]const u8 = blk: {
        const prog_path = p.path_buf[0..p.path_len];
        const dir = std.fs.path.dirnameWindows(prog_path) orelse break :blk null;
        const sep = if (std.mem.endsWith(u8, dir, "\\")) "" else "\\";
        break :blk std.fmt.bufPrint(&own_buf, "{s}{s}{s}.ZDL", .{ dir, sep, name }) catch null;
    };
    var lib_buf: [32]u8 = undefined;
    const boot_lib: ?[]const u8 = if (fs.bootDrive()) |d|
        std.fmt.bufPrint(&lib_buf, "{c}:\\LIBS\\{s}.ZDL", .{ d.letter, name }) catch null
    else
        null;
    for ([_]?[]const u8{ own, boot_lib }) |candidate| {
        const full = candidate orelse continue;
        if (try loadFrom(&p.libraries, name, full)) |table| return table;
    }
    return error.NotFound;
}

// The library at a full path, any name: as load, but found
// again by that path (C:\X\Y.CP314-ZDOS_X86_64.ZDL)
pub fn loadAt(p: *api.Program, full: []const u8) Error!*const anyopaque {
    if (p.libraries.findAt(full)) |l| return l.table;
    return try loadFrom(&p.libraries, "", full) orelse error.NotFound;
}

// The library at full ("C:\APPS\X.ZDL"): a shared copy
// loaded from there already, else loaded now; null if
// there is no such file
fn loadFrom(held: *Held, name: []const u8, full: []const u8) Error!?*const anyopaque {
    var s = shared_list;
    while (s) |l| : (s = l.next) {
        if (!l.isAt(full)) continue;
        held.hold(l, try newHold());
        l.users += 1;
        return l.table;
    }
    const d = fs.driveByLetter(full[0]) orelse return null;
    const extra = @sizeOf(Record) + full.len;
    const img = loader.loadImageExtra(d, full[2..], loader.library_magic, extra) catch |err| switch (err) {
        error.NotFound, error.PathNotFound => return null,
        else => return err,
    };
    errdefer img.free();
    if (img.header.end < at_init + 8) return error.Invalid;
    const shared = img.field(at_flags) & flag_shared != 0;
    // before its start-up runs, so nothing fails after it:
    const new_hold: ?*Hold = if (shared) try newHold() else null;
    errdefer if (new_hold) |h| freeHold(h);
    const init_at = img.field(at_init);
    if (init_at >= img.header.end) return error.Invalid;
    if (init_at != 0) {
        const init: Init = @ptrFromInt(img.base() + @as(usize, @intCast(init_at)));
        // the program's arguments (KERNEL.ZDL's GetCommandLine):
        const start = api.start(if (tasks.world().program) |p| p.args else "");
        if (!init(&start)) return error.Invalid;
    }
    const l: *Record = @ptrFromInt(img.base() + loader.extraAt(img.header.end));
    l.* = .{
        .name = undefined,
        .name_len = name.len,
        .path_len = full.len,
        .shared = shared,
        .image = img,
        .table = @ptrFromInt(img.base() + @as(usize, @intCast(img.header.entry))),
        .users = 1,
    };
    @memcpy(l.name[0..name.len], name);
    @memcpy(l.path(), full);
    if (new_hold) |h| {
        l.next = shared_list;
        if (shared_list) |first| first.prev = l;
        shared_list = l;
        held.hold(l, h);
    } else {
        l.next = held.private;
        held.private = l;
    }
    return l.table;
}

// The library of p's that holds addr, and addr's offset in it
pub fn holding(p: *const api.Program, addr: usize) ?struct { name: []const u8, offset: usize } {
    const held = &p.libraries;
    var h = held.shared;
    while (h) |x| : (h = x.next) {
        const l = x.lib;
        if (addr >= l.image.base() and addr < l.image.base() + l.image.pages * 4096)
            return .{ .name = l.label(), .offset = addr - l.image.base() };
    }
    var r = held.private;
    while (r) |l| : (r = l.next) {
        if (addr >= l.image.base() and addr < l.image.base() + l.image.pages * 4096)
            return .{ .name = l.label(), .offset = addr - l.image.base() };
    }
    return null;
}

// p ended: its libraries go, a shared one when its last user has
pub fn programEnded(p: *api.Program) void {
    const held = &p.libraries;
    var h = held.shared;
    while (h) |x| {
        h = x.next;
        const l = x.lib;
        freeHold(x);
        l.users -= 1;
        if (l.users > 0) continue;
        if (l.prev) |b| b.next = l.next else shared_list = l.next;
        if (l.next) |a| a.prev = l.prev;
        const img = l.image;
        img.free();
    }
    var r = held.private;
    while (r) |l| {
        r = l.next;
        // the record goes with its image:
        const img = l.image;
        img.free();
    }
    held.* = .{};
}

// 1-8 letters, digits, '_' or '-', in capitals
fn upper(name: []const u8, buf: *[max_name]u8) Error![]const u8 {
    if (name.len == 0 or name.len > max_name) return error.BadName;
    for (name, 0..) |c, i| {
        if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return error.BadName;
        buf[i] = std.ascii.toUpper(c);
    }
    return buf[0..name.len];
}
