// P9.SYS: folders of another computer as drives (9P2000.L):
// of the host over virtio in virtual machines, of a server
// over TCP (DRIVES= in P9.CFG)
const std = @import("std");
const drv = @import("drv");
const virtio = @import("common/virtio.zig");
const mmio = @import("common/mmio.zig");
const link = @import("p9/link.zig");
const wire = @import("wire");

pub const zdos_file_version = [4]u8{ 0, 4, 0, 0 };

export const zdos_driver_ids = [_]drv.PciId{
    .{ .vendor = 0x1AF4, .device = 0x1009 },
    .{ .vendor = 0x1AF4, .device = 0x1049 },
    drv.no_device,
    .{ .vendor = 0, .device = 0 },
};

var api: *const drv.Api = undefined;

// REQUESTS

const Op = wire.Op;
const Flag = wire.Flag;
const no_fid = wire.no_fid;
const head_bytes = wire.head_bytes;

const Error = error{
    NotFound,
    PathNotFound,
    AlreadyExists,
    AccessDenied,
    WriteProtected,
    DiskFull,
    TooManyOpen,
    OutOfMemory,
    InvalidName,
    NameTooLong,
    DeviceError,
    NotSupported,
    NotADirectory,
    IsADirectory,
    DirNotEmpty,
    InvalidArgument,
    Lost, // the connection
};

const error_answer = Op.error_ + 1;
const data_head = 11; // before data: a count too
const most_data = 512 * 1024;

// The host's error numbers are Linux's
fn failure(number: u32) Error {
    return switch (number) {
        1, 13, 16, 26 => error.AccessDenied,
        2 => error.NotFound,
        12 => error.OutOfMemory,
        17 => error.AlreadyExists,
        20 => error.NotADirectory,
        21 => error.IsADirectory,
        18, 38, 40, 95 => error.NotSupported,
        22 => error.InvalidArgument,
        23, 24 => error.TooManyOpen,
        28, 122 => error.DiskFull,
        30 => error.WriteProtected,
        36 => error.NameTooLong,
        39 => error.DirNotEmpty,
        1002 => error.PathNotFound, // p9srv
        else => error.DeviceError,
    };
}

// A folder of the host or of a server. Requests go one at a time.
const Share = struct {
    link: ?link.Link = null, // null: virtio
    paths: bool = false, // wire.zdos_version
    space: drv.FsVolumeInfo = .{}, // the last known
    space_at: ?u64 = null,
    device: virtio.Device = .{},
    queue: virtio.Queue = .{},
    out: [*]align(4096) u8 = undefined, // the request
    in: [*]align(4096) u8 = undefined, // the answer
    len: usize = 0,
    data_max: u32 = 0,
    tag: [64]u8 = undefined,
    tag_len: usize = 0,
    dead: bool = false,
    on: bool = false,
    away: bool = false, // until it is used again
    letter: u8 = 0, // as in DRIVES=
    changes: u32 = 0, // made by us
    coming: [2]Coming = undefined, // the first comes first
    coming_n: usize = 0,

    fn begin(s: *Share, op: u8) void {
        s.len = 4;
        s.put(u8, op);
        s.put(u16, if (op == Op.version) wire.no_tag else if (op == Op.clunk) clunk_tag else 0);
    }

    fn put(s: *Share, comptime T: type, v: T) void {
        std.mem.writeInt(T, s.out[s.len..][0..@sizeOf(T)], v, .little);
        s.len += @sizeOf(T);
    }

    fn putText(s: *Share, text: []const u8) void {
        s.put(u16, @intCast(text.len));
        @memcpy(s.out[s.len..][0..text.len], text);
        s.len += text.len;
    }

    // With '/' between the names
    fn putPath(s: *Share, path: []const u8) Error!void {
        const p = std.mem.trim(u8, path, "\\");
        if (p.len > most_path) return error.NameTooLong;
        const at = s.len + 2;
        s.putText(p);
        std.mem.replaceScalar(u8, s.out[at..][0..p.len], '\\', '/');
    }

    fn get(s: *const Share, comptime T: type, at: usize) T {
        return std.mem.readInt(T, s.in[at..][0..@sizeOf(T)], .little);
    }

    fn call(s: *Share) Error!void {
        return s.callWith(&.{}, &.{});
    }

    // Sends the request and give; the data goes to take
    fn callWith(s: *Share, give: []const u8, take: []u8) Error!void {
        if (s.dead) return error.DeviceError;
        std.mem.writeInt(u32, s.out[0..4], @intCast(s.len + give.len), .little);
        if (s.link) |*l| {
            // Two long messages at once would block both ends:
            if (give.len > 4096) try s.takeComing(l, 0);
            try s.submit(l, give);
            return s.collect(l, take);
        }
        const d = s.queue.descs();
        d[0] = .{ .addr = @intFromPtr(s.out), .len = @intCast(s.len), .flags = virtio.desc_next, .next = 1 };
        var n: u16 = 1;
        if (give.len > 0) {
            d[n] = .{ .addr = @intFromPtr(give.ptr), .len = @intCast(give.len), .flags = virtio.desc_next, .next = n + 1 };
            n += 1;
        }
        d[n] = .{ .addr = @intFromPtr(s.in), .len = if (take.len > 0) data_head else 4096, .flags = virtio.desc_write, .next = 0 };
        if (take.len > 0) {
            d[n].flags |= virtio.desc_next;
            d[n].next = n + 1;
            d[n + 1] = .{ .addr = @intFromPtr(take.ptr), .len = @intCast(take.len), .flags = virtio.desc_write, .next = 0 };
        }
        s.queue.offer(0);
        s.queue.ring();
        try s.wait();
        return s.check();
    }

    fn check(s: *const Share) Error!void {
        const answer = s.in[4];
        if (answer == error_answer) return failure(s.get(u32, head_bytes));
        if (answer != s.out[4] + 1) return error.DeviceError;
    }

    fn submit(s: *Share, l: *link.Link, give: []const u8) Error!void {
        // Together in a packet if small:
        if (give.len > 0 and give.len <= 4096 - s.len) {
            @memcpy(s.out[s.len..][0..give.len], give);
            return l.send(api, s.out[0 .. s.len + give.len]);
        }
        try l.send(api, s.out[0..s.len]);
        if (give.len > 0) try l.send(api, give);
    }

    // The answer to the request, after those nobody waits for
    fn collect(s: *Share, l: *link.Link, take: []u8) Error!void {
        while (try s.takeOwed(l)) {}
        if (take.len > 0 and s.in[4] != error_answer) {
            _ = try s.takeData(l, take);
        } else try s.takeRest(l);
        return s.check();
    }

    // The head of the next answer; if nobody
    // waits for it, the rest too (true)
    fn takeOwed(s: *Share, l: *link.Link) Error!bool {
        try l.receive(api, s.in[0..head_bytes]);
        if (l.owed == 0) return false;
        const tag = s.get(u16, 5);
        if (tag != clunk_tag and tag != ahead_tag) return false;
        l.owed -= 1;
        if (tag == clunk_tag) {
            try s.takeRest(l);
            return true;
        }
        if (s.coming_n == 0) return l.lost(api);
        const c = s.coming[0];
        c.to.busy = false;
        s.coming[0] = s.coming[1];
        s.coming_n -= 1;
        if (s.in[4] == error_answer) {
            try s.takeRest(l);
            return true;
        }
        const n = try s.takeData(l, c.to.mem.?[0..c.want]);
        if (c.valid and n > 0) c.to.* = .{ .mem = c.to.mem, .share = s, .id = c.id, .stamp = c.stamp, .at = c.at, .len = n, .ends = n < c.want, .filled = c.asked, .used = ahead_clock };
        return true;
    }

    fn takeRest(s: *Share, l: *link.Link) Error!void {
        const size = s.get(u32, 0);
        if (size < head_bytes or size > 4096) return l.lost(api);
        return l.receive(api, s.in[head_bytes..size]);
    }

    fn takeData(s: *Share, l: *link.Link, to: []u8) Error!usize {
        const size = s.get(u32, 0);
        if (size < data_head) return l.lost(api);
        try l.receive(api, s.in[head_bytes..data_head]);
        const n = s.get(u32, head_bytes);
        if (n > to.len or size != data_head + n) return l.lost(api);
        try l.receive(api, to[0..n]);
        return n;
    }

    // Until only `left` of the pieces asked for are to come
    fn takeComing(s: *Share, l: *link.Link, left: usize) Error!void {
        while (s.coming_n > left) {
            if (!try s.takeOwed(l)) return l.lost(api);
        }
    }

    fn forgetComing(s: *Share) void {
        for (s.coming[0..s.coming_n]) |c| c.to.busy = false;
        s.coming_n = 0;
    }

    // Most answers come within microseconds; after that other
    // tasks run between the checks
    fn wait(s: *Share) Error!void {
        const from = api.millis();
        var spins: u32 = 0;
        while (s.queue.take() == null) : (spins +|= 1) {
            std.atomic.spinLoopHint();
            if (spins < 2_000) continue;
            if (api.millis() -% from > 30_000) {
                s.dead = true;
                return error.DeviceError;
            }
            api.yield();
        }
    }

    // FIDS: numbers for files open on the host

    fn clunk(s: *Share, fid: u32) void {
        s.begin(Op.clunk);
        s.put(u32, fid);
        if (s.link) |*l| {
            // Its answer is read with the next one:
            std.mem.writeInt(u32, s.out[0..4], @intCast(s.len), .little);
            s.submit(l, &.{}) catch return;
            l.owed += 1;
        } else s.call() catch {};
    }

    // Points fid at a path; returns the qid type
    fn walk(s: *Share, path: []const u8, fid: u32) Error!u8 {
        if (path.len > most_path) return error.NameTooLong;
        var names = std.mem.tokenizeScalar(u8, path, '\\');
        var from: u32 = root_fid;
        var kind: u8 = qid_dir;
        while (true) {
            s.begin(Op.walk);
            s.put(u32, from);
            s.put(u32, fid);
            const count_at = s.len;
            s.put(u16, 0);
            var n: u16 = 0;
            while (n < 16) : (n += 1) {
                const name = names.next() orelse break;
                if (name.len > 255) {
                    if (from == fid) s.clunk(fid);
                    return error.NameTooLong;
                }
                s.putText(name);
            }
            std.mem.writeInt(u16, s.out[count_at..][0..2], n, .little);
            const last = names.peek() == null;
            // No answer for the first name, or too few:
            const got = if (s.call()) |_| s.get(u16, head_bytes) else |err| {
                if (from == fid) s.clunk(fid);
                return if (err == error.NotFound and !(last and n == 1)) error.PathNotFound else err;
            };
            if (got < n) {
                if (from == fid) s.clunk(fid);
                return if (last and got + 1 == n) error.NotFound else error.PathNotFound;
            }
            if (n > 0) kind = s.in[head_bytes + 2 + 13 * (@as(usize, n) - 1)];
            if (last) return kind;
            from = fid;
        }
    }

    fn attributes(s: *Share, fid: u32, out: *drv.FsEntry) Error!void {
        s.begin(Op.getattr);
        s.put(u32, fid);
        s.put(u64, 0x7FF);
        try s.call();
        s.entryAt(s.in + head_bytes, out);
    }

    // The fields of an answer to getattr
    fn entryAt(_: *const Share, from: [*]const u8, out: *drv.FsEntry) void {
        const s: Fields = .{ .from = from };
        const mode = s.get(u32, 21);
        out.kind = switch (mode & 0o170000) {
            0o040000 => drv.FsKind.dir,
            0o100000 => drv.FsKind.file,
            0o120000 => drv.FsKind.symlink,
            else => drv.FsKind.other,
        };
        out.attrs = if (mode & 0o200 == 0) read_only else 0;
        out.id = s.get(u64, 13);
        out.links = @intCast(@min(s.get(u64, 33), std.math.maxInt(u32)));
        out.size = if (out.kind == drv.FsKind.dir) 0 else s.get(u64, 49);
        out.blocks = s.get(u64, 65);
        out.accessed = s.time(73);
        out.modified = s.time(89);
        out.changed = s.time(105);
        out.created = out.modified;
    }

    const Fields = struct {
        from: [*]const u8,

        fn get(f: Fields, comptime T: type, at: usize) T {
            return std.mem.readInt(T, f.from[at..][0..@sizeOf(T)], .little);
        }

        fn time(f: Fields, at: usize) drv.FsTime {
            return .{ .sec = @bitCast(f.get(u64, at)), .nsec = @truncate(f.get(u64, at + 8)) };
        }
    };

    fn readAll(s: *Share, fid: u32, out: []u8) Error!void {
        s.begin(Op.read);
        s.put(u32, fid);
        s.put(u64, 0);
        s.put(u32, @intCast(out.len));
        try s.callWith(&.{}, out);
        if (s.get(u32, head_bytes) != out.len) return error.DeviceError;
    }

    fn openFid(s: *Share, fid: u32, flags: u32) Error!void {
        s.begin(Op.lopen);
        s.put(u32, fid);
        s.put(u32, flags);
        return s.call();
    }

    const Set = struct { valid: u32, mode: u32 = 0, size: u64 = 0, accessed: drv.FsTime = .{}, modified: drv.FsTime = .{} };

    fn setAttributes(s: *Share, fid: u32, set_: Set) Error!void {
        s.begin(Op.setattr);
        s.put(u32, fid);
        s.put(u32, set_.valid);
        s.put(u32, set_.mode);
        s.put(u64, 0); // owner and group
        s.put(u64, set_.size);
        for ([_]drv.FsTime{ set_.accessed, set_.modified }) |t| {
            s.put(u64, @bitCast(t.sec));
            s.put(u64, if (t.nsec == drv.unknown_time) 0 else t.nsec);
        }
        return s.call();
    }
};

const clunk_tag = 1;
const ahead_tag = 2;
const most_path = 2048;
const attr_bytes = 153;

const root_fid = 0;
const work_fid = 1; // for one call
const work_fid2 = 2;
const first_file_fid = 16;
const first_dir_fid = first_file_fid + max_files;

const qid_dir = wire.qid_dir;
const read_only = 1; // of the FAT attributes

// READING AHEAD: small reads from a few large buffers

const ahead_bytes = 256 * 1024;
const random_bytes = 16 * 1024;
const fresh_ms = 1000; // the host may change files
const quick_ms = 300; // half a buffer read in it: a fast reader

const Ahead = struct {
    mem: ?[*]align(4096) u8 = null,
    share: ?*Share = null, // null: empty
    id: u64 = 0,
    stamp: u64 = 0,
    at: u64 = 0,
    len: usize = 0,
    ends: bool = false, // at the end of the file
    filled: u64 = 0,
    used: u64 = 0,
    busy: bool = false, // waits for its data
};

// The next pieces for a fast reader, asked for
// before they are needed (TCP only)
const Coming = struct {
    to: *Ahead,
    id: u64,
    stamp: u64,
    at: u64,
    want: usize,
    asked: u64,
    valid: bool = true,
};

var aheads = [_]Ahead{.{}} ** 8;
var ahead_clock: u64 = 0;

fn changed(f: *const File) void {
    f.share.?.changes +%= 1;
    for (&aheads) |*a| {
        if (a.share == f.share and a.id == f.id) a.share = null;
    }
    const s = f.share.?;
    for (s.coming[0..s.coming_n]) |*c| {
        if (c.id == f.id) c.valid = false;
    }
}

// Tells a file from a changed one, or a new one with its ID
fn stampOf(e: *const drv.FsEntry) u64 {
    return e.size *% 1_000_003 ^ @as(u64, @bitCast(e.modified.sec)) *% 1_000_000_007 ^ e.modified.nsec;
}

fn aheadFor(f: *const File, at: u64) ?*Ahead {
    const now = api.millis();
    for (&aheads) |*a| {
        if (a.share == f.share and a.id == f.id and at >= a.at and (at < a.at + a.len or a.ends) and now -% a.filled < fresh_ms) return a;
    }
    return null;
}

fn oldest() ?*Ahead {
    var found: ?*Ahead = null;
    for (&aheads) |*a| {
        if (a.busy) continue;
        if (a.share == null) {
            found = a;
            break;
        }
        if (found == null or a.used < found.?.used) found = a;
    }
    const best = found orelse return null;
    if (best.mem == null) best.mem = api.alloc_pages(ahead_bytes / 4096) orelse return null;
    best.share = null;
    return best;
}

// The piece from at on, unless it is here, on its way, or
// the reader was slow since `from`
fn askAhead(f: *const File, at: u64, from: u64) void {
    const s = f.share.?;
    const l = if (s.link) |*l| l else return;
    if (s.coming_n == s.coming.len or at >= f.entry.size or api.millis() -% from > quick_ms) return;
    if (comingAt(f, at) != null or aheadFor(f, at) != null) return;
    const to = oldest() orelse return;
    const want = @min(ahead_bytes, s.data_max);
    s.begin(Op.read);
    std.mem.writeInt(u16, s.out[5..7], ahead_tag, .little);
    s.put(u32, f.fid());
    s.put(u64, at);
    s.put(u32, want);
    std.mem.writeInt(u32, s.out[0..4], @intCast(s.len), .little);
    s.submit(l, &.{}) catch return;
    l.owed += 1;
    to.busy = true;
    s.coming[s.coming_n] = .{ .to = to, .id = f.id, .stamp = stampOf(&f.entry), .at = at, .want = want, .asked = api.millis() };
    s.coming_n += 1;
}

fn comingAt(f: *const File, at: u64) ?usize {
    const s = f.share.?;
    for (s.coming[0..s.coming_n], 0..) |c, i| {
        if (c.valid and c.id == f.id and at >= c.at and at < c.at + c.want) return i;
    }
    return null;
}

// Whether the piece with it was on its way (it is here then)
fn cameAhead(f: *const File, at: u64) Error!bool {
    const s = f.share.?;
    const i = comingAt(f, at) orelse return false;
    const c = s.coming[i];
    askAhead(f, c.at + c.want, c.asked);
    try s.takeComing(&s.link.?, s.coming_n - 1 - i);
    return aheadFor(f, at) != null;
}

// PATHS: results of lookups, kept as long as data read ahead

const Known = struct {
    share: ?*Share = null,
    path: u64 = 0, // hashed
    changes: u32 = 0,
    at: u64 = 0,
    failed: ?Error = null, // null: entry is valid
    entry: drv.FsEntry = .{},
};
const known_count = 1024;
const known_pages = (known_count * @sizeOf(Known) + 4095) / 4096;
var knowns: ?*[known_count]Known = null;

const hash_start: u64 = 0xCBF29CE484222325;

fn hashed(from: u64, text: []const u8) u64 {
    var h = from;
    for (text) |c| h = (h ^ c) *% 0x100000001B3;
    return h;
}

fn hashOf(path: []const u8) u64 {
    return hashed(hash_start, std.mem.trimRight(u8, path, "\\"));
}

fn recall(s: *Share, path: u64) ?*const Known {
    const k = &(knowns orelse return null)[@intCast(path % known_count)];
    if (k.share != s or k.path != path or k.changes != s.changes) return null;
    return if (api.millis() -% k.at < fresh_ms) k else null;
}

fn keep(s: *Share, path: u64, result: Error!drv.FsEntry) void {
    const k = &(knowns orelse return)[@intCast(path % known_count)];
    k.* = .{ .share = s, .path = path, .changes = s.changes, .at = api.millis() };
    if (result) |e| {
        k.entry = e;
        k.entry.name = null;
    } else |err| k.failed = err;
}

// VOLUMES AND ENTRIES

const max_files = 128;
const max_dirs = 64;

const File = struct {
    share: ?*Share = null, // null: free
    // Over TCP, to open it again on a new connection:
    path: ?[*]align(4096) u8 = null, // a page, kept with the slot
    path_len: usize = 0,
    writable: bool = false,
    connection: u32 = 0,
    // As attributes gave it, or asked for lately:
    entry: drv.FsEntry = .{},
    entry_at: ?u64 = null,
    entry_changes: u32 = 0,
    id: u64 = 0,
    next: u64 = 0, // where the last read ended

    fn fid(f: *const File) u32 {
        return @intCast(first_file_fid + (@intFromPtr(f) - @intFromPtr(&files[0])) / @sizeOf(File));
    }
};

const dir_bytes = 32 * 1024;

const Dir = struct {
    share: ?*Share = null,
    mem: [*]align(4096) u8 = undefined,
    at: usize = 0,
    len: usize = 0,
    offset: u64 = 0,
    path: u64 = 0, // hashed
    connection: u32 = 0,

    fn fid(d: *const Dir) u32 {
        return @intCast(first_dir_fid + (@intFromPtr(d) - @intFromPtr(&dirs[0])) / @sizeOf(Dir));
    }
};

var shares = [_]Share{.{}} ** 16;
var share_count: usize = 0;
var files = [_]File{.{}} ** max_files;
var dirs = [_]Dir{.{}} ** max_dirs;

fn shareOf(p: *anyopaque) *Share {
    return @ptrCast(@alignCast(p));
}

fn fileOf(p: *anyopaque) *File {
    return @ptrCast(@alignCast(p));
}

fn code(result: Error!void) u32 {
    result catch |err| return numberOf(err);
    return 0;
}

fn numberOf(err: Error) u32 {
    return drv.errorCode(if (err == error.Lost) error.DeviceError else err);
}

// CONNECTIONS
// A server may go away and come back: what can be asked twice
// is, over a new connection.

fn connected(s: *Share) Error!void {
    const l = if (s.link) |*l| l else return;
    if (l.alive(api)) return;
    s.forgetComing();
    s.away = true;
    try l.open(api);
    start(s, l.folderName()) catch |err| {
        l.close(api);
        return if (err == error.AccessDenied) err else error.Lost;
    };
    l.ready();
    s.away = false;
}

fn connectionOf(s: *const Share) u32 {
    return if (s.link) |*l| l.connections else 0;
}

fn twice(s: *Share, comptime f: anytype, args: anytype) Error!void {
    try reach(s);
    var lost_at: ?u64 = null;
    while (true) {
        return @call(.auto, f, args) catch |err| {
            if (err != error.Lost) return err;
            if (lost_at == null) lost_at = api.millis();
            if (api.millis() -% lost_at.? > restart_ms) {
                s.away = true;
                return err;
            }
            try connectAgain(s);
            continue;
        };
    }
}

const restart_ms = 3_000;

// One that is away, or was never there, is tried only once
fn reach(s: *Share) Error!void {
    if (s.away or connectionOf(s) == 0) return connected(s);
    return connectAgain(s);
}

// Refused: a server that restarts is back soon
fn connectAgain(s: *Share) Error!void {
    const from = api.millis();
    while (true) {
        return connected(s) catch |err| {
            const now = api.millis();
            if (err != error.Lost or s.link.?.failed_at != null or now -% from > restart_ms) return err;
            while (api.millis() -% now < 50) api.yield();
            continue;
        };
    }
}

// The same for an open file
fn onFile(f: *File, comptime function: anytype, args: anytype) Error!void {
    const s = f.share orelse return error.InvalidArgument;
    return twice(s, struct {
        fn run(file: *File, a: @TypeOf(args)) Error!void {
            try openAgain(file);
            return @call(.auto, function, a);
        }
    }.run, .{ f, args });
}

fn openAgain(f: *File) Error!void {
    const s = f.share.?;
    if (f.connection == connectionOf(s)) return;
    var e: drv.FsEntry = .{};
    try openAt(s, f.path.?[0..f.path_len], if (f.writable) Flag.read_write else 0, 0, f.fid(), &e);
    // Another file by now:
    if (e.id != f.id) {
        s.clunk(f.fid());
        return error.DeviceError;
    }
    f.connection = connectionOf(s);
}

// An existing file; with p9srv flags may also create it
fn openAt(s: *Share, path: []const u8, flags: u32, bits: u32, fid: u32, e: *drv.FsEntry) Error!void {
    if (s.paths) {
        s.begin(Op.open);
        s.put(u32, root_fid);
        s.put(u32, fid);
        s.put(u32, flags);
        s.put(u32, bits & 0o7777);
        try s.putPath(path);
        try s.call();
        return s.entryAt(s.in + head_bytes, e);
    }
    const kind = try s.walk(path, fid);
    errdefer s.clunk(fid);
    if (kind & qid_dir != 0) return error.IsADirectory;
    try s.openFid(fid, flags);
    return s.attributes(fid, e);
}

// "\A\B" as "\A" and "B"
fn split(path: []const u8) Error![2][]const u8 {
    const at = std.mem.lastIndexOfScalar(u8, path, '\\') orelse return error.InvalidName;
    if (at + 1 == path.len) return error.InvalidName;
    if (path.len - at > 256) return error.NameTooLong;
    return .{ path[0..at], path[at + 1 ..] };
}

fn walkFolder(s: *Share, path: []const u8, fid: u32) Error!void {
    _ = s.walk(path, fid) catch |err| return if (err == error.NotFound) error.PathNotFound else err;
}

const table: drv.Fs = .{
    .slots = drv.slotsOf(drv.Fs),
    .mount = noMount,
    .unmount = nothing,
    .forget = nothing,
    .sync = noSync,
    .info = info,
    .set_label = null,
    .stat = stat,
    .open = open,
    .read = read,
    .write = write,
    .set_size = setSize,
    .commit = commit,
    .close = close,
    .fstat = fstat,
    .fset = fset,
    .open_dir = openDir,
    .read_dir = readDir,
    .close_dir = closeDir,
    .make_dir = makeDir,
    .remove = remove,
    .rename = rename,
    .set = set,
    .link = null,
    .symlink = null,
    .read_link = null,
    .get_xattr = null,
    .set_xattr = null,
    .list_xattr = null,
    .remove_xattr = null,
};

// No sectors:
fn noMount(_: *const drv.FsDevice, _: ?*anyopaque) callconv(drv.cc) ?*anyopaque {
    return null;
}

fn nothing(_: *anyopaque) callconv(drv.cc) void {}

fn noSync(_: *anyopaque) callconv(drv.cc) u32 {
    return 0;
}

fn info(p: *anyopaque, out: *drv.FsVolumeInfo) callconv(drv.cc) void {
    const s = shareOf(p);
    if (!s.away and (s.space_at == null or api.millis() -% s.space_at.? >= fresh_ms)) {
        s.space_at = api.millis();
        twice(s, askSpace, .{s}) catch {};
    }
    out.* = s.space;
    out.flags = drv.FsVolumeFlag.unix_names;
    if (s.away) {
        out.size = 0;
        out.free = 0;
        out.flags |= drv.FsVolumeFlag.away;
    }
    out.label_len = @intCast(s.tag_len);
    @memcpy(out.label[0..s.tag_len], s.tag[0..s.tag_len]);
    @memcpy(out.name[0..2], "9P");
}

fn askSpace(s: *Share) Error!void {
    s.begin(Op.statfs);
    s.put(u32, root_fid);
    try s.call();
    const block = s.get(u32, 11);
    s.space = .{ .block_size = block, .size = s.get(u64, 15) *| block, .free = s.get(u64, 31) *| block };
}

fn stat(p: *anyopaque, path: [*]const u8, len: usize, out: *drv.FsEntry) callconv(drv.cc) u32 {
    const s = shareOf(p);
    return code(twice(s, statPath, .{ s, path[0..len], out }));
}

fn statPath(s: *Share, path: []const u8, out: *drv.FsEntry) Error!void {
    const key = hashOf(path);
    const name = out.name;
    const cap = out.name_cap;
    if (recall(s, key)) |k| {
        if (k.failed) |err| return err;
        out.* = k.entry;
    } else {
        askPath(s, path, out) catch |err| {
            if (err == error.NotFound or err == error.PathNotFound) keep(s, key, err);
            return err;
        };
        keep(s, key, out.*);
    }
    out.name = name;
    out.name_cap = cap;
    giveName(path[if (std.mem.lastIndexOfScalar(u8, path, '\\')) |i| i + 1 else 0..], out);
}

fn askPath(s: *Share, path: []const u8, out: *drv.FsEntry) Error!void {
    if (s.paths) {
        s.begin(Op.look);
        s.put(u32, root_fid);
        try s.putPath(path);
        try s.call();
        return s.entryAt(s.in + head_bytes, out);
    }
    _ = try s.walk(path, work_fid);
    defer s.clunk(work_fid);
    return s.attributes(work_fid, out);
}

fn giveName(name: []const u8, out: *drv.FsEntry) void {
    const to = out.name orelse return;
    const n = @min(name.len, out.name_cap);
    @memcpy(to[0..n], name[0..n]);
    out.name_len = @intCast(n);
}

// FILES

fn open(p: *anyopaque, path: [*]const u8, len: usize, mode: u32, create: *const drv.FsCreate, out: *?*anyopaque) callconv(drv.cc) u32 {
    const f = for (&files) |*f| {
        if (f.share == null) break f;
    } else return drv.errorCode(error.TooManyOpen);
    const s = shareOf(p);
    f.* = .{ .path = f.path };
    if (s.link != null) {
        if (len > most_path) return drv.errorCode(error.NameTooLong);
        if (f.path == null) f.path = api.alloc_pages(1) orelse return drv.errorCode(error.OutOfMemory);
        @memcpy(f.path.?[0..len], path[0..len]);
        f.path_len = len;
    }
    twice(s, openPath, .{ s, path[0..len], mode, create.mode, f }) catch |err| return numberOf(err);
    f.share = s;
    f.writable = mode != drv.FsOpen.read;
    f.connection = connectionOf(s);
    f.id = f.entry.id;
    if (mode == drv.FsOpen.write) changed(f);
    known(f);
    out.* = f;
    return 0;
}

// f.entry is what the file is now
fn known(f: *File) void {
    for (&aheads) |*a| {
        if (a.share == f.share and a.id == f.id and a.stamp != stampOf(&f.entry)) a.share = null;
    }
    const s = f.share.?;
    for (s.coming[0..s.coming_n]) |*c| {
        if (c.id == f.id and c.stamp != stampOf(&f.entry)) c.valid = false;
    }
    f.entry_at = api.millis();
    f.entry_changes = f.share.?.changes;
}

fn openPath(s: *Share, path: []const u8, mode: u32, bits: u32, f: *File) Error!void {
    const fid = f.fid();
    const flags: u32 = switch (mode) {
        drv.FsOpen.read => 0,
        drv.FsOpen.write => Flag.read_write | Flag.truncate,
        else => Flag.read_write,
    };
    openAt(s, path, flags, 0, fid, &f.entry) catch |err| {
        if (err != error.NotFound or mode == drv.FsOpen.read) return err;
        s.changes +%= 1;
        if (s.paths) return openAt(s, path, Flag.read_write | Flag.create, bits, fid, &f.entry);
        const parts = try split(path);
        try walkFolder(s, parts[0], fid);
        errdefer s.clunk(fid);
        s.begin(Op.lcreate);
        s.put(u32, fid);
        s.putText(parts[1]);
        s.put(u32, Flag.read_write | Flag.create);
        s.put(u32, bits & 0o7777);
        s.put(u32, 0);
        try s.call();
        return s.attributes(fid, &f.entry);
    };
}

fn read(p: *anyopaque, at: u64, buf: [*]u8, len: usize, got: *usize) callconv(drv.cc) u32 {
    got.* = 0;
    const f = fileOf(p);
    return code(onFile(f, readAt, .{ f, at, buf[0..len], got }));
}

fn readAt(f: *File, at: u64, buf: []u8, got: *usize) Error!void {
    while (got.* < buf.len) {
        const pos = at + got.*;
        const rest = buf[got.*..];
        if (aheadFor(f, pos)) |a| {
            if (pos >= a.at + a.len) return;
            const from: usize = @intCast(pos - a.at);
            const n = @min(rest.len, a.len - from);
            @memcpy(rest[0..n], a.mem.?[from..][0..n]);
            ahead_clock += 1;
            a.used = ahead_clock;
            got.* += n;
            f.next = pos + n;
            if (from + n >= a.len / 2 and a.len >= ahead_bytes / 2 and !a.ends) askAhead(f, a.at + a.len, a.filled);
            continue;
        }
        if (try cameAhead(f, pos)) continue;
        // Large reads go straight to the caller, but
        // over TCP the next piece can be on its way:
        const s = f.share.?;
        if (rest.len < ahead_bytes / 2 or s.link != null and pos == f.next) if (oldest()) |a| {
            const want: usize = if (pos == f.next) ahead_bytes else @max(random_bytes, rest.len);
            a.len = try readHost(f, pos, a.mem.?[0..want]);
            if (a.len == 0) return;
            a.* = .{ .mem = a.mem, .share = f.share, .id = f.id, .stamp = stampOf(&f.entry), .at = pos, .len = a.len, .ends = a.len < @min(want, s.data_max), .filled = api.millis(), .used = ahead_clock };
            continue;
        };
        const n = try readHost(f, pos, rest);
        got.* += n;
        f.next = pos + n;
        if (n == 0) return;
    }
}

fn readHost(f: *File, at: u64, buf: []u8) Error!usize {
    const s = f.share.?;
    const want = buf[0..@min(buf.len, s.data_max)];
    s.begin(Op.read);
    s.put(u32, f.fid());
    s.put(u64, at);
    s.put(u32, @intCast(want.len));
    try s.callWith(&.{}, want);
    return @min(want.len, s.get(u32, head_bytes));
}

fn write(p: *anyopaque, at: u64, data: [*]const u8, len: usize, got: *usize) callconv(drv.cc) u32 {
    const f = fileOf(p);
    got.* = 0;
    if (f.share == null) return drv.errorCode(error.InvalidArgument);
    changed(f);
    return code(onFile(f, writeAt, .{ f, at, data[0..len], got }));
}

fn writeAt(f: *File, at: u64, data: []const u8, got: *usize) Error!void {
    while (got.* < data.len) {
        const n = try writeHost(f, at + got.*, data[got.*..]);
        if (n == 0) return error.DiskFull;
        got.* += n;
    }
}

fn writeHost(f: *File, at: u64, data: []const u8) Error!usize {
    const s = f.share.?;
    const part = data[0..@min(data.len, s.data_max)];
    s.begin(Op.write);
    s.put(u32, f.fid());
    s.put(u64, at);
    s.put(u32, @intCast(part.len));
    try s.callWith(part, &.{});
    return @min(part.len, s.get(u32, head_bytes));
}

fn setSize(p: *anyopaque, size: u64) callconv(drv.cc) u32 {
    const f = fileOf(p);
    const s = f.share orelse return drv.errorCode(error.InvalidArgument);
    changed(f);
    return code(onFile(f, Share.setAttributes, .{ s, f.fid(), Share.Set{ .valid = wire.Set.size, .size = size } }));
}

fn commit(p: *anyopaque) callconv(drv.cc) u32 {
    const f = fileOf(p);
    return code(onFile(f, flush, .{f}));
}

fn flush(f: *File) Error!void {
    const s = f.share.?;
    s.begin(Op.fsync);
    s.put(u32, f.fid());
    s.put(u32, 0);
    return s.call();
}

fn close(p: *anyopaque) callconv(drv.cc) u32 {
    const f = fileOf(p);
    const s = f.share orelse return 0;
    // A lost connection has closed it:
    if (f.connection == connectionOf(s)) s.clunk(f.fid());
    f.share = null;
    return 0;
}

fn fstat(p: *anyopaque, out: *drv.FsEntry) callconv(drv.cc) u32 {
    const f = fileOf(p);
    const s = f.share orelse return drv.errorCode(error.InvalidArgument);
    if (f.entry_at == null or f.entry_changes != s.changes or api.millis() -% f.entry_at.? >= fresh_ms) {
        onFile(f, Share.attributes, .{ s, f.fid(), &f.entry }) catch |err| return numberOf(err);
        known(f);
    }
    const name = out.name;
    const cap = out.name_cap;
    out.* = f.entry;
    out.name = name;
    out.name_cap = cap;
    return 0;
}

fn fset(p: *anyopaque, what: *const drv.FsSet) callconv(drv.cc) u32 {
    const f = fileOf(p);
    const s = f.share orelse return drv.errorCode(error.InvalidArgument);
    return code(onFile(f, change, .{ s, f.fid(), what }));
}

fn set(p: *anyopaque, path: [*]const u8, len: usize, what: *const drv.FsSet) callconv(drv.cc) u32 {
    const s = shareOf(p);
    return code(twice(s, setPath, .{ s, path[0..len], what }));
}

fn setPath(s: *Share, path: []const u8, what: *const drv.FsSet) Error!void {
    _ = try s.walk(path, work_fid);
    defer s.clunk(work_fid);
    return change(s, work_fid, what);
}

fn change(s: *Share, fid: u32, what: *const drv.FsSet) Error!void {
    const B = drv.FsSetBit;
    if (what.mask & ~@as(u32, B.attrs | B.modified | B.accessed) != 0) return error.NotSupported;
    s.changes +%= 1;
    var to: Share.Set = .{ .valid = 0, .accessed = what.accessed, .modified = what.modified };
    if (what.mask & B.accessed != 0) to.valid |= wire.Set.atime | wire.Set.atime_given;
    if (what.mask & B.modified != 0) to.valid |= wire.Set.mtime | wire.Set.mtime_given;
    if (what.mask & B.attrs != 0) {
        var e: drv.FsEntry = .{};
        try s.attributes(fid, &e);
        if ((e.attrs ^ what.attrs) & read_only != 0) {
            const mode = s.get(u32, 28) & 0o7777;
            to.valid |= wire.Set.mode;
            to.mode = if (what.attrs & read_only != 0) mode & ~@as(u32, 0o222) else mode | 0o200;
        }
    }
    if (to.valid != 0) try s.setAttributes(fid, to);
}

// FOLDERS

fn openDir(p: *anyopaque, path: [*]const u8, len: usize, out: *?*anyopaque) callconv(drv.cc) u32 {
    const d = for (&dirs) |*d| {
        if (d.share == null) break d;
    } else return drv.errorCode(error.TooManyOpen);
    const s = shareOf(p);
    twice(s, openFolder, .{ s, path[0..len], d }) catch |err| return numberOf(err);
    out.* = d;
    return 0;
}

fn openFolder(s: *Share, path: []const u8, d: *Dir) Error!void {
    var e: drv.FsEntry = .{};
    if (s.paths) {
        try openAt(s, path, 0, 0, d.fid(), &e);
    } else {
        const kind = try s.walk(path, d.fid());
        errdefer s.clunk(d.fid());
        if (kind & qid_dir == 0) return error.NotADirectory;
        try s.openFid(d.fid(), 0);
    }
    errdefer s.clunk(d.fid());
    if (s.paths and e.kind != drv.FsKind.dir) return error.NotADirectory;
    d.* = .{ .share = s, .path = hashOf(path), .connection = connectionOf(s), .mem = api.alloc_pages(dir_bytes / 4096) orelse return error.OutOfMemory };
}

fn readDir(p: *anyopaque, out: *drv.FsEntry) callconv(drv.cc) u32 {
    const d: *Dir = @ptrCast(@alignCast(p));
    const more = nextEntry(d, out) catch |err| return numberOf(err);
    return if (more) 0 else drv.fs_end;
}

fn nextEntry(d: *Dir, out: *drv.FsEntry) Error!bool {
    const s = d.share orelse return error.InvalidArgument;
    const extra: usize = if (s.paths) attr_bytes else 0;
    while (true) {
        if (d.at + 24 > d.len) {
            // The rest of a listing is gone with its connection:
            if (d.connection != connectionOf(s)) return error.Lost;
            s.begin(if (s.paths) Op.list else Op.readdir);
            s.put(u32, d.fid());
            s.put(u64, d.offset);
            s.put(u32, dir_bytes);
            try s.callWith(&.{}, d.mem[0..dir_bytes]);
            d.len = @min(dir_bytes, s.get(u32, head_bytes));
            d.at = 0;
            if (d.len < 24) return false;
        }
        // Entry layout, qid (13), offset (8), type (1), name:
        const e = d.mem[d.at..d.len];
        const n: usize = std.mem.readInt(u16, e[22..24], .little);
        if (24 + n + extra > e.len) return error.DeviceError;
        const name = e[24..][0..n];
        d.offset = std.mem.readInt(u64, e[13..21], .little);
        d.at += 24 + n + extra;
        if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
        if (s.paths) {
            s.entryAt(e.ptr + 24 + n, out);
        } else {
            s.begin(Op.walk);
            s.put(u32, d.fid());
            s.put(u32, work_fid);
            s.put(u16, 1);
            s.putText(name);
            s.call() catch |err| if (err == error.Lost) return err else continue; // deleted meanwhile
            defer s.clunk(work_fid);
            try s.attributes(work_fid, out);
        }
        keep(s, hashed(hashed(d.path, "\\"), name), out.*);
        giveName(name, out);
        return true;
    }
}

fn closeDir(p: *anyopaque) callconv(drv.cc) void {
    const d: *Dir = @ptrCast(@alignCast(p));
    const s = d.share orelse return;
    if (d.connection == connectionOf(s)) s.clunk(d.fid());
    api.free_pages(d.mem, dir_bytes / 4096);
    d.share = null;
}

fn makeDir(p: *anyopaque, path: [*]const u8, len: usize, create: *const drv.FsCreate) callconv(drv.cc) u32 {
    return code(makeFolder(shareOf(p), path[0..len], create.mode));
}

// Its fid; p9srv takes paths, from the root
fn folderOf(s: *Share, path: []const u8, fid: u32) Error!u32 {
    if (s.paths) return root_fid;
    try walkFolder(s, path, fid);
    return fid;
}

fn makeFolder(s: *Share, path: []const u8, bits: u32) Error!void {
    try reach(s);
    s.changes +%= 1;
    const parts = try split(path);
    const folder = try folderOf(s, parts[0], work_fid);
    defer if (folder != root_fid) s.clunk(folder);
    s.begin(Op.mkdir);
    s.put(u32, folder);
    if (s.paths) try s.putPath(path) else s.putText(parts[1]);
    s.put(u32, bits & 0o7777);
    s.put(u32, 0);
    return s.call();
}

fn remove(p: *anyopaque, path: [*]const u8, len: usize) callconv(drv.cc) u32 {
    return code(removePath(shareOf(p), path[0..len]));
}

fn removePath(s: *Share, path: []const u8) Error!void {
    try reach(s);
    s.changes +%= 1;
    const parts = try split(path);
    var flags: u32 = Flag.remove_any;
    if (!s.paths) {
        const kind = try s.walk(path, work_fid);
        s.clunk(work_fid);
        flags = if (kind & qid_dir != 0) Flag.remove_dir else 0;
    }
    const folder = try folderOf(s, parts[0], work_fid);
    defer if (folder != root_fid) s.clunk(folder);
    s.begin(Op.unlinkat);
    s.put(u32, folder);
    if (s.paths) try s.putPath(path) else s.putText(parts[1]);
    s.put(u32, flags);
    return s.call();
}

fn rename(p: *anyopaque, from: [*]const u8, from_len: usize, to: [*]const u8, to_len: usize) callconv(drv.cc) u32 {
    return code(renamePath(shareOf(p), from[0..from_len], to[0..to_len]));
}

fn renamePath(s: *Share, from: []const u8, to: []const u8) Error!void {
    try reach(s);
    s.changes +%= 1;
    const a = try split(from);
    const b = try split(to);
    if (from.len + to.len > most_path) return error.NameTooLong;
    const fa = try folderOf(s, a[0], work_fid);
    defer if (fa != root_fid) s.clunk(fa);
    const fb = try folderOf(s, b[0], work_fid2);
    defer if (fb != root_fid) s.clunk(fb);
    s.begin(Op.renameat);
    s.put(u32, fa);
    if (s.paths) try s.putPath(from) else s.putText(a[1]);
    s.put(u32, fb);
    if (s.paths) try s.putPath(to) else s.putText(b[1]);
    try s.call();
    // Open files are found under the new name:
    if (s.link != null) for (&files) |*f| {
        if (f.share != s or !std.mem.startsWith(u8, f.path.?[0..f.path_len], from)) continue;
        const rest = f.path.?[from.len..f.path_len];
        if (rest.len > 0 and rest[0] != '\\' or to.len + rest.len > most_path) continue;
        std.mem.copyForwards(u8, f.path.?[to.len..][0..rest.len], rest);
        @memcpy(f.path.?[0..to.len], to);
        f.path_len = to.len + rest.len;
    };
}

// START

var key_buf: [4096]u8 = undefined;
var keys: []const u8 = "";

export fn zdos_driver_init(a: *const drv.Api, dev: *const drv.Device) callconv(drv.cc) bool {
    if (a.slots < drv.slotsOf(drv.Api)) return false;
    api = a;
    if (knowns == null) if (api.alloc_pages(known_pages)) |p| {
        knowns = @ptrCast(@alignCast(p));
        for (knowns.?) |*k| k.* = .{};
    };
    if (dev.vendor == drv.no_vendor) return servers();
    const s = newShare() orelse return false;
    if (!connect(s, dev) or !api.register_volume(&table, s, 0)) {
        s.device.stop();
        return false;
    }
    share_count += 1;
    return true;
}

fn newShare() ?*Share {
    if (share_count == shares.len) return null;
    const s = &shares[share_count];
    s.* = .{};
    s.out = api.alloc_pages(1) orelse return null;
    s.in = api.alloc_pages(1) orelse return null;
    return s;
}

// The removed share of l, else a new one, else any removed one
fn shareFor(l: *const link.Link) ?*Share {
    for (shares[0..share_count]) |*s| {
        if (!s.on and s.link != null and s.link.?.same(l)) return s;
    }
    if (newShare()) |s| {
        share_count += 1;
        return s;
    }
    for (shares[0..share_count]) |*s| {
        if (!s.on and s.link != null) return s;
    }
    return null;
}

fn removeShare(s: *Share) void {
    api.unregister_volume(s);
    s.on = false;
    for (&files) |*f| {
        if (f.share == s) f.share = null;
    }
    for (&dirs) |*d| {
        if (d.share != s) continue;
        api.free_pages(d.mem, dir_bytes / 4096);
        d.share = null;
    }
    s.forgetComing();
    for (&aheads) |*a| {
        if (a.share == s) a.share = null;
    }
    if (knowns) |all| for (all) |*k| {
        if (k.share == s) k.share = null;
    };
    s.link.?.close(api);
}

// DRIVES=: drives at once, each connected when first used.
// Also after a change: only the differences are applied.
fn servers() bool {
    var buf: [1024]u8 = undefined;
    const len = api.setting("P9.CFG", 6, "DRIVES", 6, &buf, buf.len);
    if (len <= 0 and share_count == 0) return false;
    const path = "\\CONF\\P9.KEY";
    const n = api.read_file(path, path.len, &key_buf, key_buf.len);
    keys = key_buf[0..@intCast(@max(n, 0))];
    const Wanted = struct { link: link.Link, letter: u8, there: bool = false };
    const S = struct {
        var wanted: [shares.len]Wanted = undefined;
    };
    var count: usize = 0;
    var names = std.mem.tokenizeAny(u8, buf[0..@min(buf.len, @as(usize, @intCast(@max(len, 0))))], ", \t");
    while (names.next()) |x| {
        // M=HOST...: as M:
        const assigned = x.len > 2 and x[1] == '=';
        const name = if (assigned) x[2..] else x;
        const l = link.Link.parse(name) orelse {
            log("P9.CFG: not HOST[:PORT][/FOLDER]: ");
            log(x);
            log("\n");
            continue;
        };
        if (count == S.wanted.len) break;
        S.wanted[count] = .{ .link = l, .letter = if (assigned) std.ascii.toUpper(x[0]) else 0 };
        count += 1;
    }
    const wanted = S.wanted[0..count];
    for (shares[0..share_count]) |*s| {
        if (!s.on) continue;
        for (wanted) |*w| {
            if (w.there or w.letter != s.letter or !w.link.same(&s.link.?)) continue;
            w.there = true;
            break;
        } else removeShare(s);
    }
    // Those with a letter first:
    for ([_]bool{ true, false }) |assigned| for (wanted) |*w| {
        if (w.there or (w.letter != 0) != assigned) continue;
        const s = shareFor(&w.link) orelse {
            log("P9.SYS: no room for another drive\n");
            break;
        };
        const kept = .{ s.out, s.in };
        s.* = .{ .link = w.link, .letter = w.letter, .out = kept[0], .in = kept[1] };
        // Unknown until it is used, or info would connect now:
        s.space_at = api.millis();
        s.tag_len = @min(w.link.label().len, s.tag.len);
        @memcpy(s.tag[0..s.tag_len], w.link.label()[0..s.tag_len]);
        s.on = api.register_volume(&table, s, w.letter);
    };
    return share_count > 0;
}

fn log(text: []const u8) void {
    api.log(text.ptr, text.len);
}

fn connect(s: *Share, dev: *const drv.Device) bool {
    if (!s.device.start(api, dev, 1)) return false; // 1: it has a tag
    if (!s.device.addQueue(api, &s.queue, 0)) return false;
    s.device.ready();
    s.tag_len = @min(mmio.read16(s.device.config), s.tag.len);
    for (s.tag[0..s.tag_len], 0..) |*c, i| c.* = mmio.read8(s.device.config + 2 + i);
    start(s, "") catch return false;
    return true;
}

fn start(s: *Share, folder: []const u8) Error!void {
    s.paths = s.link != null and try agree(s, wire.zdos_version);
    if (!s.paths and !try agree(s, wire.std_version)) return error.NotSupported;
    const key = if (s.link) |*l| wire.keyFor(keys, l.host[0..l.host_len]) else "";
    const with_key = key.len > 0 and try prove(s, folder, key);
    s.begin(Op.attach);
    s.put(u32, root_fid);
    s.put(u32, if (with_key) work_fid else no_fid);
    s.putText("zdos");
    s.putText(folder);
    s.put(u32, 0);
    try s.call();
    if (with_key) s.clunk(work_fid);
}

fn agree(s: *Share, version: []const u8) Error!bool {
    s.begin(Op.version);
    s.put(u32, most_data + 24);
    s.putText(version);
    try s.call();
    const size = s.get(u32, head_bytes);
    const n = s.get(u16, head_bytes + 4);
    if (size < 8192 or n != version.len or !std.mem.eql(u8, s.in[head_bytes + 6 ..][0..n], version)) return false;
    s.data_max = @min(most_data, (size - 24) & ~@as(u32, 4095));
    return true;
}

// False: the server wants no key
fn prove(s: *Share, folder: []const u8, key: []const u8) Error!bool {
    s.begin(Op.auth);
    s.put(u32, work_fid);
    s.putText("zdos");
    s.putText(folder);
    s.put(u32, 0);
    s.call() catch |err| return if (err == error.Lost) err else false;
    var nonce: [32]u8 = undefined;
    try s.readAll(work_fid, &nonce);
    const now = [_]u64{ api.millis(), @bitCast(api.now().sec), api.now().nsec, connectionOf(s), @intFromPtr(s) };
    const p = link.Proof.make(key, folder, &nonce, std.mem.asBytes(&now));
    s.begin(Op.write);
    s.put(u32, work_fid);
    s.put(u64, 0);
    s.put(u32, wire.proof_bytes);
    // A wrong key: the server hangs up:
    s.callWith(&p.out, &.{}) catch return error.AccessDenied;
    var answer: [32]u8 = undefined;
    try s.readAll(work_fid, &answer);
    if (!std.mem.eql(u8, &answer, &p.expected)) return error.AccessDenied;
    return true;
}
