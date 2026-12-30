// FILES: Win32's file calls on ZDOS's (UTF-8 paths; '/' taken as '\').
// Reads and writes are synchronous: an OVERLAPPED gives the offset.
const std = @import("std");
const zdos = @import("zdos");
const program = @import("program.zig");
const abi = @import("abi");
const kern = @import("../kernel.zig");
const fschanges = @import("fschanges.zig");
const clock = @import("clock.zig");
const sync = @import("sync.zig");
const comm = @import("comm.zig");
const ports = @import("ports.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const CW = ?[*:0]const u16;
const CA = ?[*:0]const u8;
const SA = ?*const k.SECURITY_ATTRIBUTES;

fn F() *const abi.FilesApi {
    return kern.api().files;
}

const GENERIC_READ: DWORD = 0x80000000;
const GENERIC_WRITE: DWORD = 0x40000000;
const FILE_WRITE_DATA: DWORD = 0x0002;
const FILE_APPEND_DATA: DWORD = 0x0004;
const CREATE_NEW = 1;
const CREATE_ALWAYS = 2;
const OPEN_EXISTING = 3;
const OPEN_ALWAYS = 4;
const TRUNCATE_EXISTING = 5;
const FILE_SHARE_DELETE: DWORD = 0x4;
const FILE_FLAG_BACKUP_SEMANTICS: DWORD = 0x02000000;
const FILE_FLAG_DELETE_ON_CLOSE: DWORD = 0x04000000;
pub const ATTR_DIRECTORY: DWORD = 0x10;
const ATTR_NORMAL: DWORD = 0x80;
const INVALID_ATTRIBUTES: DWORD = 0xFFFFFFFF;

// AN OPEN FILE: ZDOS's handle and where reads and writes go
pub const File = struct {
    // -1: a folder (BACKUP_SEMANTICS), -2: NUL; -10, -11, -12: the
    // standard input, output, error output (ZDOS's console calls):
    fd: i32,
    pos: u64 = 0,
    append: bool = false,
    pipe: bool = false,
    console: bool = false,
    screen: u8 = 0, // a console's screen buffer (console.zig)
    path: []u8 = &.{},
    delete_on_close: bool = false,
    // a COM port (comm.zig): its COMMTIMEOUTS, as SetCommTimeouts left
    // them, and the event mask
    com: bool = false,
    timeouts: [5]DWORD = .{ 0, 0, 0, 0, 0 },
    comm_mask: DWORD = 0,
    // an I/O completion port's (ports.zig), and its key
    port: HANDLE = 0,
    port_key: usize = 0,
    skip_port_on_success: bool = false,
};

fn closeFile(p: *anyopaque) void {
    const f: *File = @ptrCast(@alignCast(p));
    if (f.fd >= 0) F().close(f.fd);
    if (f.delete_on_close and f.path.len > 0) _ = F().delete_file(f.path.ptr, f.path.len);
    if (f.path.len > 0) a.free(f.path);
    a.destroy(f);
}

// THE STANDARD HANDLES: Windows' are real handles; these stand
// for the program's standard streams (and CONIN$ / CONOUT$)
pub const std_base: HANDLE = 0x7FFF0000;
pub const std_in = -10;
pub const std_out = -11;
pub const std_err = -12;
var std_files = [3]File{ .{ .fd = std_in, .console = true }, .{ .fd = std_out, .console = true }, .{ .fd = std_err, .console = true } };
var std_handles = [3]HANDLE{ std_base, std_base + 4, std_base + 8 };
var std_checked = false;

pub fn isStd(h: HANDLE) bool {
    return h >= std_base and h < std_base + 12 and h % 4 == 0;
}

// A redirected stream is a file (or pipe), not the console
fn checkStd() void {
    if (std_checked) return;
    std_checked = true;
    const c = kern.api().console;
    std_files[0].console = !c.input_redirected();
    std_files[1].console = !c.output_redirected();
    std_files[2].console = !c.error_redirected();
}

fn isStream(f: *const File) bool {
    return f.fd <= std_in and f.fd >= std_err;
}

pub fn fileOf(h: HANDLE) ?*File {
    if (isStd(h)) {
        checkStd();
        return &std_files[(h - std_base) / 4];
    }
    return kern.get(File, h, .file);
}

pub fn isConsole(h: HANDLE) bool {
    const f = fileOf(h) orelse return false;
    return f.console;
}

pub fn GetStdHandle(which: DWORD) callconv(cc) HANDLE {
    const i: usize = switch (which) {
        0xFFFFFFF6 => 0, // STD_INPUT_HANDLE (-10)
        0xFFFFFFF5 => 1, // STD_OUTPUT_HANDLE (-11)
        0xFFFFFFF4 => 2, // STD_ERROR_HANDLE (-12)
        else => {
            kern.setError(E.INVALID_HANDLE);
            return kern.invalid;
        },
    };
    return std_handles[i];
}

pub fn SetStdHandle(which: DWORD, h: HANDLE) callconv(cc) BOOL {
    const i: usize = switch (which) {
        0xFFFFFFF6 => 0,
        0xFFFFFFF5 => 1,
        0xFFFFFFF4 => 2,
        else => return kern.failWith(E.INVALID_HANDLE),
    };
    std_handles[i] = h;
    return 1;
}

// OPENING

fn exists(path: []const u8, dir: ?*bool) bool {
    var e: abi.DirEntry = undefined;
    if (F().stat(path.ptr, path.len, &e)) {
        if (dir) |d| d.* = e.is_dir;
        return true;
    }
    if (isRoot(path)) {
        if (dir) |d| d.* = true;
        return true;
    }
    return false;
}

// C:\ (and C:): a drive's root, which stat may not give
fn isRoot(path: []const u8) bool {
    return (path.len == 2 or (path.len == 3 and path[2] == '\\')) and path[1] == ':' and std.ascii.isAlphabetic(path[0]);
}

fn open(path: []const u8, access: DWORD, disposition: DWORD, flags: DWORD) HANDLE {
    if (std.ascii.eqlIgnoreCase(path, "CONOUT$") or std.ascii.eqlIgnoreCase(path, "CON") and access & GENERIC_WRITE != 0) return std_base + 4;
    if (std.ascii.eqlIgnoreCase(path, "CONIN$") or std.ascii.eqlIgnoreCase(path, "CON")) return std_base;
    const f = a.create(File) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return kern.invalid;
    };
    f.* = .{ .fd = -2 };
    if (std.ascii.eqlIgnoreCase(path, "NUL")) return kern.newHandle(.file, f, closeFile);
    // COM1 ... COM4 (\\.\COM1: the prefix gone): ZDOS's port, one
    // program's at a time:
    if (comm.isPort(path)) {
        f.fd = F().open(path.ptr, path.len, .update);
        if (f.fd < 0) {
            const e = kern.winError(kern.api().programs.last_error());
            closeFile(f);
            kern.setError(e);
            return kern.invalid;
        }
        f.com = true;
        return done(f, OPEN_EXISTING, true);
    }
    f.path = a.dupe(u8, path) catch &.{};
    f.delete_on_close = flags & FILE_FLAG_DELETE_ON_CLOSE != 0;
    var is_dir = false;
    const there = exists(path, &is_dir);
    if (is_dir) {
        if (flags & FILE_FLAG_BACKUP_SEMANTICS == 0) {
            closeFile(f);
            kern.setError(E.ACCESS_DENIED);
            return kern.invalid;
        }
        f.fd = -1;
        return done(f, disposition, there);
    }
    const writes = access & (GENERIC_WRITE | FILE_WRITE_DATA | FILE_APPEND_DATA) != 0;
    const err: ?DWORD = switch (disposition) {
        CREATE_NEW => if (there) E.FILE_EXISTS else null,
        OPEN_EXISTING, TRUNCATE_EXISTING => if (!there) E.FILE_NOT_FOUND else null,
        CREATE_ALWAYS, OPEN_ALWAYS => null,
        else => E.INVALID_PARAMETER,
    };
    if (err) |e| {
        closeFile(f);
        kern.setError(if (e == E.FILE_NOT_FOUND and !parentExists(path)) E.PATH_NOT_FOUND else e);
        return kern.invalid;
    }
    // read: an existing file; update: made if missing, kept:
    const mode: abi.OpenMode = if (!writes and there) .read else .update;
    f.fd = F().open(path.ptr, path.len, mode);
    if (f.fd < 0) {
        const e = kern.winError(kern.api().programs.last_error());
        closeFile(f);
        kern.setError(e);
        return kern.invalid;
    }
    if (there and (disposition == CREATE_ALWAYS or disposition == TRUNCATE_EXISTING)) _ = F().set_size(f.fd, 0);
    f.append = access & FILE_APPEND_DATA != 0 and access & FILE_WRITE_DATA == 0;
    return done(f, disposition, there);
}

// Not opened for sharing its deletion: DeleteFile and MoveFile refuse it
fn shared(h: HANDLE, share: DWORD) HANDLE {
    if (h == kern.invalid or isStd(h) or share & FILE_SHARE_DELETE != 0) return h;
    const e = kern.GetLastError();
    if (kern.get(File, h, .file)) |f| {
        if (f.fd >= 0 and !f.com) _ = F().guard(f.fd);
    }
    kern.setError(e);
    return h;
}

fn done(f: *File, disposition: DWORD, there: bool) HANDLE {
    const h = kern.newHandle(.file, f, closeFile);
    if (h == 0) return kern.invalid;
    // CREATE_ALWAYS and OPEN_ALWAYS tell whether it was there:
    kern.setError(if (there and (disposition == CREATE_ALWAYS or disposition == OPEN_ALWAYS)) E.ALREADY_EXISTS else 0);
    return h;
}

fn parentExists(path: []const u8) bool {
    const cut = std.mem.lastIndexOfScalar(u8, path, '\\') orelse return true;
    if (cut == 0) return true;
    return exists(path[0..cut], null);
}

pub fn CreateFileW(name: CW, access: DWORD, share: DWORD, _: SA, disposition: DWORD, flags: DWORD, _: HANDLE) callconv(cc) HANDLE {
    var buf: [kern.max_path]u8 = undefined;
    const path = kern.pathW(name, &buf) orelse {
        kern.setError(E.INVALID_PARAMETER);
        return kern.invalid;
    };
    return shared(open(path, access, disposition, flags), share);
}

pub fn CreateFileA(name: CA, access: DWORD, share: DWORD, _: SA, disposition: DWORD, flags: DWORD, _: HANDLE) callconv(cc) HANDLE {
    var buf: [kern.max_path]u8 = undefined;
    const path = kern.pathA(name, &buf) orelse {
        kern.setError(E.INVALID_PARAMETER);
        return kern.invalid;
    };
    return shared(open(path, access, disposition, flags), share);
}

// READING, WRITING, WHERE

fn at(f: *File, o: ?*k.OVERLAPPED) void {
    if (f.com) return; // a port: no place
    if (o) |ov| f.pos = @as(u64, ov.OffsetHigh) << 32 | ov.Offset;
    if (!f.pipe and f.fd >= 0) _ = F().seek(f.fd, f.pos);
}

pub fn ReadFile(h: HANDLE, buf: ?*anyopaque, len: DWORD, got: ?*DWORD, o: ?*k.OVERLAPPED) callconv(cc) BOOL {
    if (got) |g| g.* = 0;
    const f = fileOf(h) orelse return 0;
    if (f.fd == -2) return 1; // NUL: the end at once
    const p: [*]u8 = @ptrCast(buf orelse return kern.failWith(E.INVALID_PARAMETER));
    if (f.fd == std_in) {
        const n = kern.api().console.read_input(p, len);
        if (got) |g| g.* = @intCast(n);
        return 1;
    }
    if (f.fd < 0) return kern.failWith(E.ACCESS_DENIED);
    if (f.com) comm.beforeRead(f, len);
    at(f, o);
    const n = F().read(f.fd, p, len);
    if (n < 0) {
        // a pipe with no writer left: its end (ERROR_BROKEN_PIPE, as Windows):
        return kern.fail();
    }
    f.pos += @intCast(n);
    if (got) |g| g.* = @intCast(n);
    if (o) |ov| {
        ov.Internal = 0;
        ov.InternalHigh = @intCast(n);
        ports.completed(f, @intCast(n), ov);
    }
    if (n == 0 and f.pipe and len > 0) return kern.failWith(E.BROKEN_PIPE);
    return 1;
}

pub fn WriteFile(h: HANDLE, buf: ?*const anyopaque, len: DWORD, put: ?*DWORD, o: ?*k.OVERLAPPED) callconv(cc) BOOL {
    if (put) |p| p.* = 0;
    const f = fileOf(h) orelse return 0;
    if (f.fd == -2) {
        if (put) |p| p.* = len;
        return 1;
    }
    if (f.fd == std_out or f.fd == std_err) {
        const p: [*]const u8 = @ptrCast(buf orelse return kern.failWith(E.INVALID_PARAMETER));
        if (f.console) @import("console.zig").emit(f, p[0..len]) else if (f.fd == std_out) kern.api().console.print(p, len) else kern.api().console.print_error(p, len);
        if (put) |q| q.* = len;
        return 1;
    }
    if (f.fd < 0) return kern.failWith(E.ACCESS_DENIED);
    if (f.append) {
        const size = F().size(f.fd);
        if (size >= 0) f.pos = @intCast(size);
    }
    at(f, o);
    if (len == 0) return 1;
    const p: [*]const u8 = @ptrCast(buf orelse return kern.failWith(E.INVALID_PARAMETER));
    const n = F().write(f.fd, p, len);
    if (n < 0) return kern.fail();
    f.pos += @intCast(n);
    if (put) |q| q.* = @intCast(n);
    if (o) |ov| {
        ov.Internal = 0;
        ov.InternalHigh = @intCast(n);
        ports.completed(f, @intCast(n), ov);
    }
    return 1;
}

fn sizeOf(f: *File) ?u64 {
    if (f.fd == -2) return 0;
    if (f.fd < 0) return 0;
    const n = F().size(f.fd);
    if (n < 0) {
        _ = kern.fail();
        return null;
    }
    return @intCast(n);
}

fn moveTo(f: *File, dist: i64, method: DWORD) ?u64 {
    const base: i64 = switch (method) {
        0 => 0, // FILE_BEGIN
        1 => @intCast(f.pos), // FILE_CURRENT
        2 => @intCast(sizeOf(f) orelse return null), // FILE_END
        else => {
            kern.setError(E.INVALID_PARAMETER);
            return null;
        },
    };
    const to = base + dist;
    if (to < 0) {
        kern.setError(E.INVALID_PARAMETER); // ERROR_NEGATIVE_SEEK's cause
        return null;
    }
    f.pos = @intCast(to);
    return f.pos;
}

pub fn SetFilePointer(h: HANDLE, low: i32, high: ?*i32, method: DWORD) callconv(cc) DWORD {
    const f = fileOf(h) orelse return 0xFFFFFFFF;
    const dist: i64 = if (high) |hp| (@as(i64, hp.*) << 32) | @as(u32, @bitCast(low)) else low;
    const to = moveTo(f, dist, method) orelse return 0xFFFFFFFF;
    if (high) |hp| hp.* = @bitCast(@as(u32, @truncate(to >> 32)));
    kern.setError(0);
    return @truncate(to);
}

pub fn SetFilePointerEx(h: HANDLE, dist: i64, out: ?*i64, method: DWORD) callconv(cc) BOOL {
    const f = fileOf(h) orelse return 0;
    const to = moveTo(f, dist, method) orelse return 0;
    if (out) |o| o.* = @intCast(to);
    return 1;
}

pub fn GetFileSize(h: HANDLE, high: ?*DWORD) callconv(cc) DWORD {
    const f = fileOf(h) orelse return 0xFFFFFFFF;
    const n = sizeOf(f) orelse return 0xFFFFFFFF;
    if (high) |hp| hp.* = @truncate(n >> 32);
    kern.setError(0);
    return @truncate(n);
}

pub fn GetFileSizeEx(h: HANDLE, out: *i64) callconv(cc) BOOL {
    const f = fileOf(h) orelse return 0;
    out.* = @intCast(sizeOf(f) orelse return 0);
    return 1;
}

pub fn SetEndOfFile(h: HANDLE) callconv(cc) BOOL {
    const f = fileOf(h) orelse return 0;
    if (f.fd < 0) return kern.failWith(E.ACCESS_DENIED);
    return if (F().set_size(f.fd, f.pos)) 1 else kern.fail();
}

pub fn FlushFileBuffers(h: HANDLE) callconv(cc) BOOL {
    const f = fileOf(h) orelse return 0;
    if (f.fd < 0 or f.console or f.pipe) return 1;
    return if (F().commit(f.fd)) 1 else kern.fail();
}

pub fn GetFileType(h: HANDLE) callconv(cc) DWORD {
    const f = fileOf(h) orelse return 0; // FILE_TYPE_UNKNOWN
    if (f.console or f.fd == -2) return 2; // FILE_TYPE_CHAR
    if (isStream(f)) return 3; // redirected: as a pipe
    if (f.pipe) return 3; // FILE_TYPE_PIPE
    return 1; // FILE_TYPE_DISK
}

fn statOf(f: *File, st: *abi.StatEx) bool {
    st.* = .{ .size = @sizeOf(abi.StatEx) };
    if (f.fd >= 0 and F().fstat_ex(f.fd, st)) return true;
    if (f.path.len > 0 and F().stat_ex(f.path.ptr, f.path.len, st)) return true;
    if (f.path.len > 0 and isRoot(f.path)) {
        st.is_dir = true;
        return true;
    }
    _ = kern.fail();
    return false;
}

pub fn GetFileTime(h: HANDLE, created: ?*k.FILETIME, accessed: ?*k.FILETIME, written: ?*k.FILETIME) callconv(cc) BOOL {
    const f = fileOf(h) orelse return 0;
    var st: abi.StatEx = undefined;
    if (!statOf(f, &st)) return 0;
    if (created) |c| c.* = clock.fileTime(if (st.created.year != 0) st.created else st.modified);
    if (accessed) |c| c.* = clock.fileTime(if (st.accessed.year != 0) st.accessed else st.modified);
    if (written) |c| c.* = clock.fileTime(st.modified);
    return 1;
}

// ZDOS sets one time, the last write's
pub fn SetFileTime(h: HANDLE, _: ?*const k.FILETIME, _: ?*const k.FILETIME, written: ?*const k.FILETIME) callconv(cc) BOOL {
    const f = fileOf(h) orelse return 0;
    const wt = written orelse return 1;
    const v = clock.join(wt.*);
    // "don't change" / "stop changing":
    if (v == 0 or v == 0xFFFFFFFFFFFFFFFF) return 1;
    const t = clock.timeOf(v);
    if (f.fd >= 0 and F().fset_time(f.fd, &t)) return 1;
    if (f.path.len > 0 and F().set_time(f.path.ptr, f.path.len, &t)) return 1;
    return kern.fail();
}

fn attrsOf(attrs: u32, is_dir: bool) DWORD {
    var v: DWORD = attrs & abi.Attr.all;
    if (is_dir) v |= ATTR_DIRECTORY;
    return if (v == 0) ATTR_NORMAL else v;
}

pub fn GetFileInformationByHandle(h: HANDLE, out: *k.BY_HANDLE_FILE_INFORMATION) callconv(cc) BOOL {
    const f = fileOf(h) orelse return 0;
    var st: abi.StatEx = undefined;
    if (!statOf(f, &st)) return 0;
    out.* = .{
        .dwFileAttributes = attrsOf(st.attrs, st.is_dir),
        .ftCreationTime = clock.fileTime(if (st.created.year != 0) st.created else st.modified),
        .ftLastAccessTime = clock.fileTime(if (st.accessed.year != 0) st.accessed else st.modified),
        .ftLastWriteTime = clock.fileTime(st.modified),
        .dwVolumeSerialNumber = st.drive,
        .nFileSizeHigh = @truncate(st.file_size >> 32),
        .nFileSizeLow = @truncate(st.file_size),
        .nNumberOfLinks = @max(1, st.links),
        .nFileIndexHigh = @truncate(st.ino >> 32),
        .nFileIndexLow = @truncate(st.ino),
    };
    return 1;
}

pub fn LockFile(h: HANDLE, off_lo: DWORD, off_hi: DWORD, len_lo: DWORD, len_hi: DWORD) callconv(cc) BOOL {
    const f = fileOf(h) orelse return 0;
    if (f.fd < 0) return 1;
    const off = @as(u64, off_hi) << 32 | off_lo;
    const len = @as(u64, len_hi) << 32 | len_lo;
    return if (F().lock(f.fd, off, len, abi.LockFlags.exclusive, 0)) 1 else kern.failWith(E.LOCK_VIOLATION);
}

pub fn UnlockFile(h: HANDLE, off_lo: DWORD, off_hi: DWORD, len_lo: DWORD, len_hi: DWORD) callconv(cc) BOOL {
    const f = fileOf(h) orelse return 0;
    if (f.fd < 0) return 1;
    const off = @as(u64, off_hi) << 32 | off_lo;
    const len = @as(u64, len_hi) << 32 | len_lo;
    return if (F().unlock(f.fd, off, len)) 1 else kern.fail();
}

// LockFile's, the range starting at the OVERLAPPED's offset; waits
// for other handles' locks unless LOCKFILE_FAIL_IMMEDIATELY
pub fn LockFileEx(h: HANDLE, flags: DWORD, _: DWORD, len_lo: DWORD, len_hi: DWORD, ov: ?*k.OVERLAPPED) callconv(cc) BOOL {
    const o = ov orelse return kern.failWith(E.INVALID_PARAMETER);
    const f = fileOf(h) orelse return 0;
    if (f.fd < 0) return 1;
    const off = @as(u64, o.OffsetHigh) << 32 | o.Offset;
    const len = @as(u64, len_hi) << 32 | len_lo;
    // LOCKFILE_EXCLUSIVE_LOCK:
    const mode: u32 = if (flags & 2 != 0) abi.LockFlags.exclusive else 0;
    // LOCKFILE_FAIL_IMMEDIATELY:
    const wait: i32 = if (flags & 1 != 0) 0 else -1;
    return if (F().lock(f.fd, off, len, mode, wait)) 1 else kern.failWith(E.LOCK_VIOLATION);
}

pub fn UnlockFileEx(h: HANDLE, _: DWORD, len_lo: DWORD, len_hi: DWORD, ov: ?*k.OVERLAPPED) callconv(cc) BOOL {
    const o = ov orelse return kern.failWith(E.INVALID_PARAMETER);
    return UnlockFile(h, o.Offset, o.OffsetHigh, len_lo, len_hi);
}

// BY NAME: ATTRIBUTES, DELETING, COPYING, MOVING

fn attributes(path: []const u8) DWORD {
    var e: abi.DirEntry = undefined;
    if (F().stat(path.ptr, path.len, &e)) return attrsOf(e.attrs, e.is_dir);
    if (isRoot(path)) return ATTR_DIRECTORY;
    _ = kern.fail();
    return INVALID_ATTRIBUTES;
}

pub fn GetFileAttributesW(name: CW) callconv(cc) DWORD {
    var buf: [kern.max_path]u8 = undefined;
    return attributes(kern.pathW(name, &buf) orelse return INVALID_ATTRIBUTES);
}

pub fn GetFileAttributesA(name: CA) callconv(cc) DWORD {
    var buf: [kern.max_path]u8 = undefined;
    return attributes(kern.pathA(name, &buf) orelse return INVALID_ATTRIBUTES);
}

pub fn GetFileAttributesExW(name: CW, _: i32, out: *k.WIN32_FILE_ATTRIBUTE_DATA) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    const path = kern.pathW(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER);
    var st: abi.StatEx = .{ .size = @sizeOf(abi.StatEx) };
    if (!F().stat_ex(path.ptr, path.len, &st)) {
        if (!isRoot(path)) return kern.fail();
        st.is_dir = true;
    }
    out.* = .{
        .dwFileAttributes = attrsOf(st.attrs, st.is_dir),
        .ftCreationTime = clock.fileTime(if (st.created.year != 0) st.created else st.modified),
        .ftLastAccessTime = clock.fileTime(if (st.accessed.year != 0) st.accessed else st.modified),
        .ftLastWriteTime = clock.fileTime(st.modified),
        .nFileSizeHigh = @truncate(st.file_size >> 32),
        .nFileSizeLow = @truncate(st.file_size),
    };
    return 1;
}

fn setAttributes(path: []const u8, attrs: DWORD) BOOL {
    return if (F().set_attributes(path.ptr, path.len, @truncate(attrs & abi.Attr.all))) 1 else kern.fail();
}

pub fn SetFileAttributesW(name: CW, attrs: DWORD) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    return setAttributes(kern.pathW(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER), attrs);
}

pub fn SetFileAttributesA(name: CA, attrs: DWORD) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    return setAttributes(kern.pathA(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER), attrs);
}

fn delete(path: []const u8) BOOL {
    if (F().guarded(path.ptr, path.len)) return kern.failWith(E.SHARING_VIOLATION);
    return if (F().delete_file(path.ptr, path.len)) 1 else kern.fail();
}

pub fn DeleteFileW(name: CW) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    return delete(kern.pathW(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER));
}

pub fn DeleteFileA(name: CA) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    return delete(kern.pathA(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER));
}

fn copy(from: []const u8, to: []const u8, fail_if_exists: bool) BOOL {
    var is_dir = false;
    if (exists(to, &is_dir)) {
        if (fail_if_exists) return kern.failWith(E.FILE_EXISTS);
        if (is_dir) return kern.failWith(E.ACCESS_DENIED);
        // ZDOS's copy refuses an existing target:
        if (delete(to) == 0) return 0;
    }
    return if (F().copy(from.ptr, from.len, to.ptr, to.len)) 1 else kern.fail();
}

pub fn CopyFileW(from: CW, to: CW, fail_if_exists: BOOL) callconv(cc) BOOL {
    var b1: [kern.max_path]u8 = undefined;
    var b2: [kern.max_path]u8 = undefined;
    return copy(kern.pathW(from, &b1) orelse return kern.failWith(E.INVALID_PARAMETER), kern.pathW(to, &b2) orelse return kern.failWith(E.INVALID_PARAMETER), fail_if_exists != 0);
}

pub fn CopyFileA(from: CA, to: CA, fail_if_exists: BOOL) callconv(cc) BOOL {
    var b1: [kern.max_path]u8 = undefined;
    var b2: [kern.max_path]u8 = undefined;
    return copy(kern.pathA(from, &b1) orelse return kern.failWith(E.INVALID_PARAMETER), kern.pathA(to, &b2) orelse return kern.failWith(E.INVALID_PARAMETER), fail_if_exists != 0);
}

// The progress routine isn't called: the copy is one step
pub fn CopyFileExW(from: CW, to: CW, _: ?k.COPY_PROGRESS, _: ?*anyopaque, cancel: ?*BOOL, flags: DWORD) callconv(cc) BOOL {
    // ERROR_REQUEST_ABORTED:
    if (cancel) |c| if (c.* != 0) return kern.failWith(1235);
    // COPY_FILE_FAIL_IF_EXISTS:
    return CopyFileW(from, to, @intFromBool(flags & 1 != 0));
}

pub fn CopyFileExA(from: CA, to: CA, f: ?k.COPY_PROGRESS, data: ?*anyopaque, cancel: ?*BOOL, flags: DWORD) callconv(cc) BOOL {
    var b1: [kern.max_path]u16 = undefined;
    var b2: [kern.max_path]u16 = undefined;
    return CopyFileExW(wideZ(from, &b1), wideZ(to, &b2), f, data, cancel, flags);
}

const MOVEFILE_REPLACE_EXISTING: DWORD = 1;
const MOVEFILE_COPY_ALLOWED: DWORD = 2;

fn move(from: []const u8, to_in: ?[]const u8, flags: DWORD) BOOL {
    // no target: delete (MOVEFILE_DELAY_UNTIL_REBOOT's use):
    const to = to_in orelse return delete(from);
    var is_dir = false;
    if (exists(to, &is_dir) and !std.ascii.eqlIgnoreCase(from, to)) {
        if (flags & MOVEFILE_REPLACE_EXISTING == 0 or is_dir) return kern.failWith(E.ALREADY_EXISTS);
        if (delete(to) == 0) return 0;
    }
    if (F().guarded(from.ptr, from.len)) return kern.failWith(E.SHARING_VIOLATION);
    if (F().move(from.ptr, from.len, to.ptr, to.len)) return 1;
    if (flags & MOVEFILE_COPY_ALLOWED == 0) return kern.fail();
    // another drive: copied, then deleted:
    if (!F().copy(from.ptr, from.len, to.ptr, to.len)) return kern.fail();
    return delete(from);
}

pub fn MoveFileW(from: CW, to: CW) callconv(cc) BOOL {
    return MoveFileExW(from, to, MOVEFILE_COPY_ALLOWED);
}

pub fn MoveFileA(from: CA, to: CA) callconv(cc) BOOL {
    var b1: [kern.max_path]u8 = undefined;
    var b2: [kern.max_path]u8 = undefined;
    return move(kern.pathA(from, &b1) orelse return kern.failWith(E.INVALID_PARAMETER), kern.pathA(to, &b2), MOVEFILE_COPY_ALLOWED);
}

pub fn MoveFileExW(from: CW, to: CW, flags: DWORD) callconv(cc) BOOL {
    var b1: [kern.max_path]u8 = undefined;
    var b2: [kern.max_path]u8 = undefined;
    return move(kern.pathW(from, &b1) orelse return kern.failWith(E.INVALID_PARAMETER), kern.pathW(to, &b2), flags);
}

pub fn MoveFileWithProgressW(from: CW, to: CW, _: ?k.COPY_PROGRESS, _: ?*anyopaque, flags: DWORD) callconv(cc) BOOL {
    return MoveFileExW(from, to, flags);
}

// The new file in the old one's place (no backup kept apart: the
// backup name, given, gets a copy of the old file first)
pub fn ReplaceFileW(old_name: CW, new_name: CW, backup: CW, _: DWORD, _: ?*anyopaque, _: ?*anyopaque) callconv(cc) BOOL {
    var b1: [kern.max_path]u8 = undefined;
    var b2: [kern.max_path]u8 = undefined;
    const to = kern.pathW(old_name, &b1) orelse return kern.failWith(E.INVALID_PARAMETER);
    const from = kern.pathW(new_name, &b2) orelse return kern.failWith(E.INVALID_PARAMETER);
    if (!exists(to, null)) return kern.failWith(E.FILE_NOT_FOUND);
    if (backup != null and CopyFileW(old_name, backup, 0) == 0) return 0;
    return move(from, to, MOVEFILE_REPLACE_EXISTING | MOVEFILE_COPY_ALLOWED);
}

pub fn CreateHardLinkW(_: CW, _: CW, _: ?*anyopaque) callconv(cc) BOOL {
    return kern.failWith(E.NOT_SUPPORTED);
}

pub fn CreateHardLinkA(_: CA, _: CA, _: ?*anyopaque) callconv(cc) BOOL {
    return kern.failWith(E.NOT_SUPPORTED);
}

pub fn GetCompressedFileSizeW(name: CW, high: ?*DWORD) callconv(cc) DWORD {
    var buf: [kern.max_path]u8 = undefined;
    const path = kern.pathW(name, &buf) orelse return 0xFFFFFFFF;
    var e: abi.DirEntry = undefined;
    if (!F().stat(path.ptr, path.len, &e)) {
        _ = kern.fail();
        return 0xFFFFFFFF;
    }
    if (high) |hp| hp.* = @truncate(e.size >> 32);
    kern.setError(0);
    return @truncate(e.size);
}

// FOLDERS AND PATHS

// TEMP, else TMP, else the boot drive's \TEMP; with a '\' after it.
// A folder with no drive (TEMP=\TEMP) is on the boot drive.
fn tempPath(buf: []u8) []const u8 {
    for ([_][]const u8{ "TEMP", "TMP" }) |name| {
        const n = kern.api().programs.get_var(name.ptr, name.len, buf.ptr + 2, buf.len - 3);
        if (n > 0 and n < buf.len - 3) {
            var len: usize = @intCast(n);
            if (buf[2] == '\\' or buf[2] == '/') {
                buf[0] = bootDrive();
                buf[1] = ':';
                len += 2;
            } else std.mem.copyForwards(u8, buf[0..len], buf[2..][0..len]);
            if (buf[len - 1] != '\\') {
                buf[len] = '\\';
                len += 1;
            }
            return buf[0..len];
        }
    }
    const s = std.fmt.bufPrint(buf, "{c}:\\TEMP\\", .{bootDrive()}) catch return "C:\\";
    _ = F().make_dir(s.ptr, s.len - 1);
    return s;
}

pub fn bootDrive() u8 {
    var buf: [300]u8 = undefined;
    const n = kern.api().programs.get_var("COMSPEC", 7, &buf, buf.len);
    return if (n > 1 and buf[1] == ':') std.ascii.toUpper(buf[0]) else 'C';
}

pub fn GetTempPathW(cap: DWORD, out: ?[*]u16) callconv(cc) DWORD {
    var buf: [kern.max_path]u8 = undefined;
    return kern.outW(tempPath(&buf), out, cap);
}

pub fn GetTempPathA(cap: DWORD, out: ?[*]u8) callconv(cc) DWORD {
    var buf: [kern.max_path]u8 = undefined;
    return kern.outA(tempPath(&buf), out, cap);
}

var temp_counter: u32 = 0;

// PATH\PRE<hex>.TMP; unique 0: a new name, made as an empty file
pub fn GetTempFileNameW(dir: CW, prefix: CW, unique: u32, out: ?[*]u16) callconv(cc) u32 {
    var db: [kern.max_path]u8 = undefined;
    var pb: [64]u8 = undefined;
    const d = kern.pathW(dir, &db) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const pre_all = if (prefix) |p| zdos.win32.fromWide(p, -1, &pb) else "";
    const pre = pre_all[0..@min(3, pre_all.len)];
    const sep: []const u8 = if (d.len > 0 and d[d.len - 1] != '\\') "\\" else "";
    var nb: [kern.max_path]u8 = undefined;
    var n: u32 = if (unique != 0) unique else @truncate(kern.api().time.millis());
    var tries: u32 = 0;
    while (tries < 0x10000) : (tries += 1) {
        const v: u16 = @truncate(if (unique != 0) n else n +% temp_counter);
        temp_counter +%= 1;
        const name = std.fmt.bufPrint(&nb, "{s}{s}{s}{X}.TMP", .{ d, sep, pre, v }) catch return @intCast(kern.failWith(E.INVALID_PARAMETER));
        if (unique != 0) {
            _ = kern.outW(name, out, 260);
            return unique;
        }
        if (exists(name, null)) continue;
        const fd = F().open(name.ptr, name.len, .write);
        if (fd < 0) return @intCast(kern.fail());
        F().close(fd);
        _ = kern.outW(name, out, 260);
        return v;
    }
    n = 0;
    return @intCast(kern.failWith(80)); // ERROR_FILE_EXISTS
}

// The full path, and where its last part starts
// From the current folder by text alone, as Windows' (the path
// needn't be there): '/' as '\', "." and ".." taken out, ".." at a
// root staying there; "\\..." names the kernel's
fn fullPath(path: []const u8, buf: []u8) ?[]const u8 {
    if (path.len >= 2 and isSep(path[0]) and isSep(path[1])) return kernelFullPath(path, buf);
    var cwd_b: [kern.max_path]u8 = undefined;
    var jb: [kern.max_path * 2]u8 = undefined;
    const drive = path.len >= 2 and path[1] == ':';
    const joined: []const u8 = blk: {
        if (drive and path.len >= 3 and isSep(path[2])) break :blk path;
        // "D:x": that drive's root, then x:
        if (drive) break :blk std.fmt.bufPrint(&jb, "{s}\\{s}", .{ path[0..2], path[2..] }) catch return null;
        const here = cwd(&cwd_b);
        if (here.len < 2) return kernelFullPath(path, buf);
        if (path.len >= 1 and isSep(path[0])) break :blk std.fmt.bufPrint(&jb, "{s}{s}", .{ here[0..2], path }) catch return null;
        break :blk std.fmt.bufPrint(&jb, "{s}\\{s}", .{ std.mem.trimRight(u8, here, "\\"), path }) catch return null;
    };
    if (buf.len < 3) return null;
    @memcpy(buf[0..2], joined[0..2]);
    buf[2] = '\\';
    var n: usize = 3;
    var parts = std.mem.tokenizeAny(u8, joined[2..], "\\/");
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, ".")) continue;
        if (std.mem.eql(u8, part, "..")) {
            // back to the previous '\' (never past the root's):
            if (n > 3) {
                n -= 1;
                while (n > 3 and buf[n - 1] != '\\') n -= 1;
            }
            continue;
        }
        if (n > 3) {
            if (n >= buf.len) return null;
            buf[n] = '\\';
            n += 1;
        }
        if (n + part.len > buf.len) return null;
        @memcpy(buf[n..][0..part.len], part);
        n += part.len;
    }
    // a trailing separator kept, as Windows':
    if (joined.len > 3 and isSep(joined[joined.len - 1]) and n > 3) {
        if (n >= buf.len) return null;
        buf[n] = '\\';
        n += 1;
    }
    return buf[0..n];
}

fn isSep(c: u8) bool {
    return c == '\\' or c == '/';
}

fn kernelFullPath(path: []const u8, buf: []u8) ?[]const u8 {
    const n = F().full_path(path.ptr, path.len, buf.ptr, buf.len);
    if (n == 0 or n > buf.len) {
        _ = kern.fail();
        return null;
    }
    return buf[0..n];
}

pub fn GetFullPathNameW(name: CW, cap: DWORD, out: ?[*]u16, part: ?*?[*]u16) callconv(cc) DWORD {
    var b1: [kern.max_path]u8 = undefined;
    var b2: [kern.max_path]u8 = undefined;
    const path = kern.pathW(name, &b1) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const full = fullPath(path, &b2) orelse return 0;
    const n = kern.outW(full, out, cap);
    if (n < cap) if (part) |p| {
        const cut = if (std.mem.lastIndexOfScalar(u8, full, '\\')) |i| i + 1 else 0;
        p.* = if (cut == full.len) null else out.? + kern.wideLen(full[0..cut]);
    };
    return n;
}

pub fn GetFullPathNameA(name: CA, cap: DWORD, out: ?[*]u8, part: ?*?[*]u8) callconv(cc) DWORD {
    var b1: [kern.max_path]u8 = undefined;
    var b2: [kern.max_path]u8 = undefined;
    const path = kern.pathA(name, &b1) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const full = fullPath(path, &b2) orelse return 0;
    const n = kern.outA(full, out, cap);
    if (n < cap) if (part) |p| {
        const cut = if (std.mem.lastIndexOfScalar(u8, full, '\\')) |i| i + 1 else 0;
        p.* = if (cut == full.len) null else out.? + cut;
    };
    return n;
}

// NAME(.EXT) in PATH's folders (';' between), else the program's
// folder, the current one, the system's, the PATH variable's
pub fn SearchPathW(dirs: CW, name: CW, ext: CW, cap: DWORD, out: ?[*]u16, part: ?*?[*]u16) callconv(cc) DWORD {
    var nb: [kern.max_path]u8 = undefined;
    var eb: [16]u8 = undefined;
    var db: [2048]u8 = undefined;
    const n = kern.pathW(name, &nb) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const e: []const u8 = if (ext) |x| blk: {
        const len = zdos.win32.wideLen(x);
        if (len >= eb.len or std.mem.indexOfScalar(u8, n, '.') != null) break :blk "";
        break :blk zdos.win32.fromWide(x, @intCast(len), &eb);
    } else "";
    var list: []const u8 = undefined;
    if (dirs) |d| {
        list = zdos.win32.fromWide(d, @intCast(zdos.win32.wideLen(d)), &db);
    } else {
        var pb: [kern.max_path]u8 = undefined;
        var cb: [kern.max_path]u8 = undefined;
        var sb: [kern.max_path]u8 = undefined;
        var vb: [1024]u8 = undefined;
        const cur = fullPath(".", &cb) orelse "";
        const env = program.variable("PATH", &vb) orelse "";
        list = std.fmt.bufPrint(&db, "{s};{s};{s};{s}", .{ program.ownFolder(&pb), cur, program.systemFolder(&sb), env }) catch
            return @intCast(kern.failWith(E.FILE_NOT_FOUND));
    }
    var it = std.mem.tokenizeScalar(u8, list, ';');
    while (it.next()) |dir| {
        var cand: [kern.max_path]u8 = undefined;
        const sep: []const u8 = if (std.mem.endsWith(u8, dir, "\\")) "" else "\\";
        const path = std.fmt.bufPrint(&cand, "{s}{s}{s}{s}", .{ dir, sep, n, e }) catch continue;
        var isdir = false;
        if (!exists(path, &isdir) or isdir) continue;
        var fb: [kern.max_path]u8 = undefined;
        const full = fullPath(path, &fb) orelse continue;
        const r = kern.outW(full, out, cap);
        if (r < cap) if (part) |p| {
            const cut = if (std.mem.lastIndexOfScalar(u8, full, '\\')) |i| i + 1 else 0;
            p.* = out.? + kern.wideLen(full[0..cut]);
        };
        return r;
    }
    return @intCast(kern.failWith(E.FILE_NOT_FOUND));
}

// The open file's full name, after the \\?\ prefix (VOLUME_NAME_NONE:
// without it and the drive)
pub fn GetFinalPathNameByHandleW(h: HANDLE, out: ?[*]u16, cap: DWORD, flags: DWORD) callconv(cc) DWORD {
    const f = fileOf(h) orelse return 0;
    if (f.path.len == 0) return @intCast(kern.failWith(E.INVALID_HANDLE));
    var fb: [kern.max_path]u8 = undefined;
    const full = fullPath(f.path, &fb) orelse return 0;
    var b: [kern.max_path + 8]u8 = undefined;
    const name = if (flags & 0x4 != 0) // VOLUME_NAME_NONE: no drive
        (if (full.len >= 2 and full[1] == ':') full[2..] else full)
    else
        std.fmt.bufPrint(&b, "\\\\?\\{s}", .{full}) catch return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    return kern.outW(name, out, cap);
}

pub fn GetFinalPathNameByHandleA(h: HANDLE, out: ?[*]u8, cap: DWORD, flags: DWORD) callconv(cc) DWORD {
    var wb: [kern.max_path + 8]u16 = undefined;
    const n = GetFinalPathNameByHandleW(h, &wb, wb.len, flags);
    if (n == 0 or n >= wb.len) return 0;
    var ub: [(kern.max_path + 8) * 3]u8 = undefined;
    const len = std.unicode.utf16LeToUtf8(&ub, wb[0..n]) catch return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const o = out orelse return @intCast(len + 1);
    // too small: the size needed, its 0 counted:
    if (len + 1 > cap) return @intCast(len + 1);
    @memcpy(o[0..len], ub[0..len]);
    o[len] = 0;
    return @intCast(len);
}

// No short (8.3) names apart: the path as it is
pub fn GetLongPathNameW(name: CW, out: ?[*]u16, cap: DWORD) callconv(cc) DWORD {
    var buf: [kern.max_path]u8 = undefined;
    const path = kern.pathW(name, &buf) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    if (!exists(path, null)) return @intCast(kern.failWith(E.FILE_NOT_FOUND));
    return kern.outW(path, out, cap);
}

pub fn GetShortPathNameW(name: CW, out: ?[*]u16, cap: DWORD) callconv(cc) DWORD {
    return GetLongPathNameW(name, out, cap);
}

fn makeDir(path: []const u8) BOOL {
    if (exists(path, null)) return kern.failWith(E.ALREADY_EXISTS);
    return if (F().make_dir(path.ptr, path.len)) 1 else kern.fail();
}

pub fn CreateDirectoryW(name: CW, _: SA) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    return makeDir(kern.pathW(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER));
}

pub fn CreateDirectoryA(name: CA, _: SA) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    return makeDir(kern.pathA(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER));
}

// An empty folder only (delete_tree would take what is in it)
fn removeDir(path: []const u8) BOOL {
    const d = F().open_dir(path.ptr, path.len);
    if (d < 0) return kern.fail();
    var e: abi.DirEntry = undefined;
    var empty = true;
    while (F().read_dir(d, &e)) {
        const n = e.name();
        if (!std.mem.eql(u8, n, ".") and !std.mem.eql(u8, n, "..")) {
            empty = false;
            break;
        }
    }
    F().close(d);
    if (!empty) return kern.failWith(E.DIR_NOT_EMPTY);
    return if (F().delete_tree(path.ptr, path.len)) 1 else kern.fail();
}

pub fn RemoveDirectoryW(name: CW) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    return removeDir(kern.pathW(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER));
}

pub fn RemoveDirectoryA(name: CA) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    return removeDir(kern.pathA(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER));
}

fn cwd(buf: []u8) []const u8 {
    const n = F().get_cwd(buf.ptr, buf.len);
    return buf[0..@min(n, buf.len)];
}

pub fn GetCurrentDirectoryW(cap: DWORD, out: ?[*]u16) callconv(cc) DWORD {
    var buf: [kern.max_path]u8 = undefined;
    return kern.outW(cwd(&buf), out, cap);
}

pub fn GetCurrentDirectoryA(cap: DWORD, out: ?[*]u8) callconv(cc) DWORD {
    var buf: [kern.max_path]u8 = undefined;
    return kern.outA(cwd(&buf), out, cap);
}

pub fn SetCurrentDirectoryW(name: CW) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    const path = kern.pathW(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER);
    return if (F().set_cwd(path.ptr, path.len)) 1 else kern.fail();
}

pub fn SetCurrentDirectoryA(name: CA) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    const path = kern.pathA(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER);
    return if (F().set_cwd(path.ptr, path.len)) 1 else kern.fail();
}

// FINDING FILES: a folder's entries matched against the last part
// (* and ?, case ignored; *.* is all)

const Find = struct {
    dir: i32,
    pattern: []u8,
    // the first match, read ahead by FindFirstFile:
    first: ?abi.DirEntry = null,
};

fn closeFind(p: *anyopaque) void {
    const f: *Find = @ptrCast(@alignCast(p));
    if (f.dir >= 0) F().close(f.dir);
    a.free(f.pattern);
    a.destroy(f);
}

pub fn match(pattern: []const u8, name: []const u8) bool {
    if (std.mem.eql(u8, pattern, "*.*") or std.mem.eql(u8, pattern, "*")) return true;
    var p: usize = 0;
    var n: usize = 0;
    var star: ?usize = null;
    var back: usize = 0;
    while (n < name.len) {
        if (p < pattern.len and (pattern[p] == '?' or std.ascii.toLower(pattern[p]) == std.ascii.toLower(name[n]))) {
            p += 1;
            n += 1;
        } else if (p < pattern.len and pattern[p] == '*') {
            star = p;
            p += 1;
            back = n;
        } else if (star) |s| {
            p = s + 1;
            back += 1;
            n = back;
        } else return false;
    }
    // "name." matches "name", as Windows (a trailing dot or star):
    while (p < pattern.len and (pattern[p] == '*' or pattern[p] == '.')) p += 1;
    return p == pattern.len;
}

fn nextMatch(f: *Find) ?abi.DirEntry {
    var e: abi.DirEntry = undefined;
    while (F().read_dir(f.dir, &e)) {
        if (match(f.pattern, e.name())) return e;
    }
    return null;
}

fn findFirst(path: []const u8) ?*Find {
    const cut = std.mem.lastIndexOfAny(u8, path, "\\:");
    var dir_buf: [kern.max_path]u8 = undefined;
    const dir: []const u8 = if (cut) |c| blk: {
        // C:\name: the root is C:\, and C:name the drive's folder:
        const keep = if (path[c] == ':' or c == 0 or (c == 2 and path[1] == ':')) c + 1 else c;
        @memcpy(dir_buf[0..keep], path[0..keep]);
        break :blk dir_buf[0..keep];
    } else ".";
    const pattern = if (cut) |c| path[c + 1 ..] else path;
    if (pattern.len == 0) {
        kern.setError(E.FILE_NOT_FOUND);
        return null;
    }
    const d = F().open_dir(dir.ptr, dir.len);
    if (d < 0) {
        const e = kern.api().programs.last_error();
        kern.setError(if (e == .not_found) E.PATH_NOT_FOUND else kern.winError(e));
        return null;
    }
    const f = a.create(Find) catch {
        F().close(d);
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    f.* = .{ .dir = d, .pattern = a.dupe(u8, pattern) catch &.{} };
    f.first = nextMatch(f) orelse {
        closeFind(f);
        kern.setError(E.FILE_NOT_FOUND);
        return null;
    };
    return f;
}

fn fill(comptime Data: type, e: *const abi.DirEntry, out: *Data) void {
    out.* = std.mem.zeroes(Data);
    out.dwFileAttributes = attrsOf(e.attrs, e.is_dir);
    out.ftCreationTime = clock.fileTime(if (e.created.year != 0) e.created else e.modified);
    out.ftLastAccessTime = clock.fileTime(if (e.accessed.year != 0) e.accessed else e.modified);
    out.ftLastWriteTime = clock.fileTime(e.modified);
    out.nFileSizeHigh = @truncate(e.size >> 32);
    out.nFileSizeLow = @truncate(e.size);
    const name = e.name();
    if (@TypeOf(out.cFileName[0]) == u16) {
        _ = zdos.win32.toWide(name, &out.cFileName);
    } else {
        const n = @min(name.len, out.cFileName.len - 1);
        @memcpy(out.cFileName[0..n], name[0..n]);
    }
}

fn findHandle(f: *Find) HANDLE {
    const h = kern.newHandle(.find, f, closeFind);
    return if (h == 0) kern.invalid else h;
}

pub fn FindFirstFileW(name: CW, out: *k.WIN32_FIND_DATAW) callconv(cc) HANDLE {
    var buf: [kern.max_path]u8 = undefined;
    const path = kern.pathW(name, &buf) orelse {
        kern.setError(E.INVALID_PARAMETER);
        return kern.invalid;
    };
    const f = findFirst(path) orelse return kern.invalid;
    fill(k.WIN32_FIND_DATAW, &f.first.?, out);
    f.first = null;
    return findHandle(f);
}

pub fn FindFirstFileA(name: CA, out: *k.WIN32_FIND_DATAA) callconv(cc) HANDLE {
    var buf: [kern.max_path]u8 = undefined;
    const path = kern.pathA(name, &buf) orelse {
        kern.setError(E.INVALID_PARAMETER);
        return kern.invalid;
    };
    const f = findFirst(path) orelse return kern.invalid;
    fill(k.WIN32_FIND_DATAA, &f.first.?, out);
    f.first = null;
    return findHandle(f);
}

// FindExInfoStandard / Basic alike; search ops ignored
pub fn FindFirstFileExW(name: CW, _: i32, out: *k.WIN32_FIND_DATAW, _: i32, _: ?*anyopaque, _: DWORD) callconv(cc) HANDLE {
    return FindFirstFileW(name, out);
}

pub fn FindNextFileW(h: HANDLE, out: *k.WIN32_FIND_DATAW) callconv(cc) BOOL {
    const f = kern.get(Find, h, .find) orelse return 0;
    const e = nextMatch(f) orelse return kern.failWith(E.NO_MORE_FILES);
    fill(k.WIN32_FIND_DATAW, &e, out);
    return 1;
}

pub fn FindNextFileA(h: HANDLE, out: *k.WIN32_FIND_DATAA) callconv(cc) BOOL {
    const f = kern.get(Find, h, .find) orelse return 0;
    const e = nextMatch(f) orelse return kern.failWith(E.NO_MORE_FILES);
    fill(k.WIN32_FIND_DATAA, &e, out);
    return 1;
}

pub fn FindClose(h: HANDLE) callconv(cc) BOOL {
    _ = kern.get(Find, h, .find) orelse return 0;
    return kern.CloseHandle(h);
}

// No alternate data streams: none to find (ERROR_HANDLE_EOF)
pub fn FindFirstStreamW(_: CW, _: i32, _: ?*anyopaque, _: DWORD) callconv(cc) HANDLE {
    kern.setError(E.HANDLE_EOF);
    return kern.invalid;
}

pub fn FindNextStreamW(_: HANDLE, _: ?*anyopaque) callconv(cc) BOOL {
    return kern.failWith(E.HANDLE_EOF);
}

// CHANGE NOTIFICATIONS: the folder's fingerprint (its names, sizes, times;
// with watchSubtree its folders' too, two levels) kept;
// a wait finds the handle signaled once it differs, looked at once ZDOS
// counted a change (fschanges.zig; else every half second at most).
// FindNextChangeNotification takes the new one.

pub const Change = struct {
    path: [kern.max_path]u8 = undefined,
    len: usize = 0,
    subtree: bool = false,
    seen: u64 = 0, // the fingerprint FindNext last took
    now: u64 = 0, // the latest
    checked: u64 = 0, // when (ms)
    count: u32 = 0, // ZDOS's change count then

    fn dir(c: *const Change) []const u8 {
        return c.path[0..c.len];
    }

    // Signaled: the folder isn't as it was (lock held)
    pub fn changed(c: *Change) bool {
        const t = kern.api().time.millis();
        const look = if (fschanges.available()) fschanges.moved(c.count) else t -% c.checked >= 500 or c.checked == 0;
        if (look) {
            c.count = fschanges.now();
            c.now = fingerprint(c.dir(), if (c.subtree) 2 else 0);
            c.checked = t;
        }
        return c.now != c.seen;
    }
};

fn fingerprint(path: []const u8, depth: u32) u64 {
    var h = std.hash.Wyhash.init(depth);
    const d = zdos.openDir(path) catch return 0;
    defer d.close();
    var e: zdos.DirEntry = undefined;
    while (d.next(&e) catch false) {
        const n = e.name();
        if (std.mem.eql(u8, n, ".") or std.mem.eql(u8, n, "..")) continue;
        h.update(n);
        h.update(std.mem.asBytes(&e.size));
        h.update(std.mem.asBytes(&e.modified));
        h.update(&.{ @intFromBool(e.is_dir), e.attrs });
        if (e.is_dir and depth > 0) {
            var sb: [kern.max_path]u8 = undefined;
            const sub = std.fmt.bufPrint(&sb, "{s}{s}{s}", .{ path, if (std.mem.endsWith(u8, path, "\\")) "" else "\\", n }) catch continue;
            h.update(std.mem.asBytes(&fingerprint(sub, depth - 1)));
        }
    }
    return h.final();
}

fn closeChange(p: *anyopaque) void {
    a.destroy(@as(*Change, @ptrCast(@alignCast(p))));
}

fn watch(path: []const u8, subtree: BOOL) HANDLE {
    const d = zdos.openDir(path) catch {
        kern.setError(E.PATH_NOT_FOUND);
        return kern.invalid;
    };
    d.close();
    const c = a.create(Change) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return kern.invalid;
    };
    c.* = .{ .subtree = subtree != 0 };
    c.len = @min(path.len, c.path.len);
    @memcpy(c.path[0..c.len], path[0..c.len]);
    c.count = fschanges.now();
    c.seen = fingerprint(c.dir(), if (c.subtree) 2 else 0);
    c.now = c.seen;
    c.checked = kern.api().time.millis();
    fschanges.start();
    const h = kern.newHandle(.change, c, closeChange);
    return if (h == 0) kern.invalid else h;
}

pub fn FindFirstChangeNotificationW(path: CW, subtree: BOOL, _: DWORD) callconv(cc) HANDLE {
    var buf: [kern.max_path]u8 = undefined;
    const p = kern.pathW(path, &buf) orelse {
        kern.setError(E.INVALID_PARAMETER);
        return kern.invalid;
    };
    return watch(p, subtree);
}

// Ready for the next change: the fingerprint now is the one seen
pub fn FindNextChangeNotification(h: HANDLE) callconv(cc) BOOL {
    const c = kern.get(Change, h, .change) orelse return 0;
    c.count = fschanges.now();
    c.now = fingerprint(c.dir(), if (c.subtree) 2 else 0);
    c.seen = c.now;
    c.checked = kern.api().time.millis();
    return 1;
}

pub fn FindCloseChangeNotification(h: HANDLE) callconv(cc) BOOL {
    _ = kern.get(Change, h, .change) orelse return 0;
    return kern.CloseHandle(h);
}

// DRIVES

fn letters(buf: *[26]u8) []const u8 {
    const n = kern.api().drives.letters(buf, buf.len);
    return buf[0..@min(n, buf.len)];
}

pub fn GetLogicalDrives() callconv(cc) DWORD {
    var buf: [26]u8 = undefined;
    var mask: DWORD = 0;
    for (letters(&buf)) |l| {
        const u = std.ascii.toUpper(l);
        if (u >= 'A' and u <= 'Z') mask |= @as(DWORD, 1) << @intCast(u - 'A');
    }
    return mask;
}

pub fn GetLogicalDriveStringsW(cap: DWORD, out: ?[*]u16) callconv(cc) DWORD {
    var buf: [26]u8 = undefined;
    const ls = letters(&buf);
    const need: DWORD = @intCast(ls.len * 4 + 1);
    if (out == null or cap < need) return need;
    var i: usize = 0;
    for (ls) |l| {
        out.?[i] = std.ascii.toUpper(l);
        out.?[i + 1] = ':';
        out.?[i + 2] = '\\';
        out.?[i + 3] = 0;
        i += 4;
    }
    out.?[i] = 0;
    return need - 1;
}

// The drive a path is on: its letter, else the current folder's
pub fn driveOf(path: ?[]const u8) u8 {
    if (path) |p| if (p.len >= 2 and p[1] == ':') return std.ascii.toUpper(p[0]);
    var buf: [kern.max_path]u8 = undefined;
    const c = cwd(&buf);
    return if (c.len >= 2 and c[1] == ':') std.ascii.toUpper(c[0]) else bootDrive();
}

fn driveInfo(path: ?[]const u8, info: *abi.DriveInfo) bool {
    return kern.api().drives.info(driveOf(path), info);
}

const ERROR_NOT_READY = 21;

// A drive's volume: false (the error set) without one, or with no
// disk in it (ERROR_NOT_READY, as Windows' empty drive)
fn volumeInfo(path: ?[]const u8, info: *abi.DriveInfo) bool {
    if (!driveInfo(path, info)) {
        _ = kern.fail();
        return false;
    }
    if (!info.ready) {
        _ = kern.failWith(ERROR_NOT_READY);
        return false;
    }
    return true;
}

const DRIVE_NO_ROOT_DIR = 1;
const DRIVE_REMOVABLE = 2;
const DRIVE_FIXED = 3;

fn driveType(path: ?[]const u8) u32 {
    var info: abi.DriveInfo = undefined;
    if (!driveInfo(path, &info)) return DRIVE_NO_ROOT_DIR;
    return if (info.floppy or info.removable) DRIVE_REMOVABLE else DRIVE_FIXED;
}

pub fn GetDriveTypeW(root: CW) callconv(cc) u32 {
    var buf: [kern.max_path]u8 = undefined;
    return driveType(kern.pathW(root, &buf));
}

pub fn GetDriveTypeA(root: CA) callconv(cc) u32 {
    var buf: [kern.max_path]u8 = undefined;
    return driveType(kern.pathA(root, &buf));
}

pub fn GetDiskFreeSpaceW(root: CW, spc: ?*DWORD, bps: ?*DWORD, free: ?*DWORD, total: ?*DWORD) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    var info: abi.DriveInfo = undefined;
    if (!volumeInfo(kern.pathW(root, &buf), &info)) return 0;
    const block: u64 = if (info.block_size >= 512) info.block_size else 4096;
    if (spc) |p| p.* = @intCast(block / 512);
    if (bps) |p| p.* = 512;
    if (free) |p| p.* = @intCast(@min(info.free / block, 0xFFFFFFFF));
    if (total) |p| p.* = @intCast(@min(info.size / block, 0xFFFFFFFF));
    return 1;
}

pub fn GetDiskFreeSpaceExW(root: CW, avail: ?*u64, total: ?*u64, free: ?*u64) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    var info: abi.DriveInfo = undefined;
    if (!volumeInfo(kern.pathW(root, &buf), &info)) return 0;
    if (avail) |p| p.* = info.free;
    if (total) |p| p.* = info.size;
    if (free) |p| p.* = info.free;
    return 1;
}

pub fn GetVolumeInformationW(root: CW, label: ?[*]u16, label_cap: DWORD, serial: ?*DWORD, max_name: ?*DWORD, flags: ?*DWORD, fs: ?[*]u16, fs_cap: DWORD) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    var info: abi.DriveInfo = undefined;
    if (!volumeInfo(kern.pathW(root, &buf), &info)) return 0;
    if (label != null and label_cap > 0) _ = zdos.win32.toWide(info.label(), label.?[0..label_cap]);
    if (serial) |p| p.* = info.serial;
    if (max_name) |p| p.* = 255;
    // FILE_CASE_PRESERVED_NAMES | FILE_UNICODE_ON_DISK;
    // Unix file systems: FILE_CASE_SENSITIVE_SEARCH too:
    if (flags) |p| p.* = 0x2 | 0x4 | @as(DWORD, switch (info.file_system) {
        .mfs3, .ext2, .ext3, .ext4, .zfs => 0x1,
        else => 0,
    });
    if (fs != null and fs_cap > 0) {
        const name = switch (info.file_system) {
            .fat12, .fat16 => "FAT",
            .fat32 => "FAT32",
            .exfat => "exFAT",
            .ntfs => "NTFS",
            .mfs3 => "MINIX",
            .ext2 => "EXT2",
            .ext3 => "EXT3",
            .ext4 => "EXT4",
            .zfs => "ZFS",
            else => "UNKNOWN",
        };
        _ = zdos.win32.toWide(name, fs.?[0..fs_cap]);
    }
    return 1;
}

pub fn DeviceIoControl(_: HANDLE, _: DWORD, _: ?*anyopaque, _: DWORD, _: ?*anyopaque, _: DWORD, got: ?*DWORD, _: ?*k.OVERLAPPED) callconv(cc) BOOL {
    if (got) |g| g.* = 0;
    return kern.failWith(E.NOT_SUPPORTED);
}

// The file functions' "ANSI" is UTF-8, OEM alike
pub fn SetFileApisToOEM() callconv(cc) void {}
pub fn SetFileApisToANSI() callconv(cc) void {}
pub fn AreFileApisANSI() callconv(cc) BOOL {
    return 1;
}

// FILE MAPPINGS: views are copies, read in; a writable view of a
// file goes back to it when unmapped or flushed. Without a file:
// memory of its own, which all its views share.

const Mapping = struct {
    file: i32 = -1, // a dup of the file's ZDOS handle
    size: u64,
    writable: bool,
    memory: ?[]align(16) u8 = null, // without a file
};

const View = struct {
    mem: []align(16) u8,
    mapping: *Mapping,
    offset: u64,
    write_back: bool,
    refs_mapping: bool,
};

var views_lock: kern.Lock = .{};
var views: std.ArrayListUnmanaged(View) = .empty;

fn closeMapping(p: *anyopaque) void {
    const m: *Mapping = @ptrCast(@alignCast(p));
    if (m.file >= 0) F().close(m.file);
    if (m.memory) |mem| a.free(mem);
    a.destroy(m);
}

const PAGE_READWRITE: DWORD = 0x04;
const PAGE_WRITECOPY: DWORD = 0x08;
const PAGE_EXECUTE_READWRITE: DWORD = 0x40;

pub fn CreateFileMappingW(h: HANDLE, _: SA, protect: DWORD, high: DWORD, low: DWORD, name: CW) callconv(cc) HANDLE {
    var nb: [256]u8 = undefined;
    const nm: ?[]const u8 = if (name) |n| zdos.win32.fromWide(n, -1, &nb) else null;
    if (nm) |n| if (kern.findNamed(.mapping, n)) |found| {
        kern.setError(E.ALREADY_EXISTS);
        return found;
    };
    const m = a.create(Mapping) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return 0;
    };
    m.* = .{ .size = @as(u64, high) << 32 | low, .writable = protect & 0xFF & (PAGE_READWRITE | PAGE_EXECUTE_READWRITE) != 0 };
    if (h == kern.invalid) {
        if (m.size == 0 or m.size > std.math.maxInt(usize)) {
            a.destroy(m);
            kern.setError(E.INVALID_PARAMETER);
            return 0;
        }
        m.memory = a.alignedAlloc(u8, 16, @intCast(m.size)) catch {
            a.destroy(m);
            kern.setError(E.NOT_ENOUGH_MEMORY);
            return 0;
        };
        @memset(m.memory.?, 0);
    } else {
        const f = fileOf(h) orelse {
            a.destroy(m);
            return 0;
        };
        const size = sizeOf(f) orelse 0;
        if (m.size == 0) m.size = size;
        if (m.size == 0) {
            a.destroy(m);
            kern.setError(1006); // ERROR_FILE_INVALID: an empty file
            return 0;
        }
        if (m.size > size and m.writable) _ = F().set_size(f.fd, m.size);
        m.file = F().dup(f.fd);
    }
    const mh = kern.newHandle(.mapping, m, closeMapping);
    if (mh != 0) if (nm) |n| kern.nameObject(mh, n);
    kern.setError(0);
    return mh;
}

pub fn OpenFileMappingW(_: DWORD, _: BOOL, name: CW) callconv(cc) HANDLE {
    var nb: [256]u8 = undefined;
    const n = zdos.win32.fromWide(name orelse return @intCast(kern.failWith(E.INVALID_PARAMETER)), -1, &nb);
    return kern.findNamed(.mapping, n) orelse {
        kern.setError(E.FILE_NOT_FOUND);
        return 0;
    };
}

const FILE_MAP_WRITE: DWORD = 0x0002;
const FILE_MAP_COPY: DWORD = 0x0001;

pub fn MapViewOfFile(h: HANDLE, access: DWORD, high: DWORD, low: DWORD, bytes: usize) callconv(cc) ?*anyopaque {
    const m = kern.get(Mapping, h, .mapping) orelse return null;
    const offset = @as(u64, high) << 32 | low;
    if (offset > m.size) {
        kern.setError(E.INVALID_PARAMETER);
        return null;
    }
    const len: usize = if (bytes != 0) bytes else @intCast(m.size - offset);
    if (m.memory) |mem| {
        // memory of its own: the view is the memory:
        if (offset + len > mem.len) {
            kern.setError(E.INVALID_PARAMETER);
            return null;
        }
        return mem.ptr + @as(usize, @intCast(offset));
    }
    const mem = a.alignedAlloc(u8, 16, len) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    @memset(mem, 0);
    var done_bytes: usize = 0;
    if (F().seek(m.file, offset)) {
        while (done_bytes < len) {
            const n = F().read(m.file, mem.ptr + done_bytes, len - done_bytes);
            if (n <= 0) break;
            done_bytes += @intCast(n);
        }
    }
    const write_back = access & FILE_MAP_WRITE != 0 and access & FILE_MAP_COPY == 0 and m.writable;
    views_lock.take();
    defer views_lock.give();
    views.append(a, .{ .mem = mem, .mapping = m, .offset = offset, .write_back = write_back, .refs_mapping = true }) catch {
        a.free(mem);
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    return mem.ptr;
}

// At a chosen address: not here (no address space of its own)
pub fn MapViewOfFileEx(h: HANDLE, access: DWORD, high: DWORD, low: DWORD, bytes: usize, base: ?*anyopaque) callconv(cc) ?*anyopaque {
    if (base != null) {
        kern.setError(487); // ERROR_INVALID_ADDRESS
        return null;
    }
    return MapViewOfFile(h, access, high, low, bytes);
}

fn writeBack(v: *const View, len: usize) void {
    if (!v.write_back) return;
    if (!F().seek(v.mapping.file, v.offset)) return;
    _ = F().write(v.mapping.file, v.mem.ptr, @min(len, v.mem.len));
}

pub fn UnmapViewOfFile(p: ?*const anyopaque) callconv(cc) BOOL {
    const addr = @intFromPtr(p orelse return kern.failWith(E.INVALID_PARAMETER));
    views_lock.take();
    for (views.items, 0..) |v, i| if (@intFromPtr(v.mem.ptr) == addr) {
        _ = views.swapRemove(i);
        views_lock.give();
        writeBack(&v, v.mem.len);
        a.free(v.mem);
        return 1;
    };
    views_lock.give();
    return 1; // a view of memory of its own: nothing to do
}

pub fn FlushViewOfFile(p: ?*const anyopaque, len: usize) callconv(cc) BOOL {
    const addr = @intFromPtr(p orelse return kern.failWith(E.INVALID_PARAMETER));
    views_lock.take();
    defer views_lock.give();
    for (views.items) |*v| {
        const start = @intFromPtr(v.mem.ptr);
        if (addr >= start and addr < start + v.mem.len) writeBack(v, if (len == 0) v.mem.len else addr - start + len);
    }
    return 1;
}

// PIPES

pub fn CreatePipe(r: *HANDLE, wr: *HANDLE, _: SA, _: DWORD) callconv(cc) BOOL {
    var fds: [2]i32 = undefined;
    if (!F().pipe(&fds)) return kern.fail();
    const fr = a.create(File) catch return kern.failWith(E.NOT_ENOUGH_MEMORY);
    fr.* = .{ .fd = fds[0], .pipe = true };
    const fw = a.create(File) catch {
        a.destroy(fr);
        return kern.failWith(E.NOT_ENOUGH_MEMORY);
    };
    fw.* = .{ .fd = fds[1], .pipe = true };
    r.* = kern.newHandle(.file, fr, closeFile);
    wr.* = kern.newHandle(.file, fw, closeFile);
    return @intFromBool(r.* != 0 and wr.* != 0);
}

// The bytes waiting (a pipe's size, as fstat_ex tells it; else
// whether there are any: 1); none copied
pub fn PeekNamedPipe(h: HANDLE, _: ?*anyopaque, _: DWORD, got: ?*DWORD, avail: ?*DWORD, left: ?*DWORD) callconv(cc) BOOL {
    const f = fileOf(h) orelse return 0;
    if (got) |g| g.* = 0;
    if (left) |l| l.* = 0;
    var st: abi.StatEx = .{ .size = @sizeOf(abi.StatEx) };
    if (f.pipe and F().fstat_ex(f.fd, &st)) {
        if (avail) |v| v.* = @intCast(@min(st.file_size, 0xFFFFFFFF));
        return 1;
    }
    var p = [1]abi.PollFd{.{ .handle = f.fd, .events = 1 }};
    const n = F().poll(&p, 1, 0);
    if (avail) |v| v.* = if (n > 0 and p[0].revents & 1 != 0) 1 else 0;
    return 1;
}

// FILE INFORMATION BY CLASS: the classes programs use in
// GetFileInformationByHandleEx and SetFileInformationByHandle, the
// others ERROR_INVALID_PARAMETER

const FileBasicInfo = 0;
const FileStandardInfo = 1;
const FileNameInfo = 2;
const FileRenameInfo = 3;
const FileDispositionInfo = 4;
const FileEndOfFileInfo = 6;
const FileAttributeTagInfo = 9;
const FileDispositionInfoEx = 21;

pub fn GetFileInformationByHandleEx(h: HANDLE, class: DWORD, out: ?*anyopaque, size: DWORD) callconv(cc) BOOL {
    const f = fileOf(h) orelse return 0;
    const p = out orelse return kern.failWith(E.INVALID_PARAMETER);
    var st: abi.StatEx = undefined;
    switch (class) {
        FileBasicInfo => {
            if (size < @sizeOf(k.FILE_BASIC_INFO)) return kern.failWith(E.BAD_LENGTH);
            if (!statOf(f, &st)) return 0;
            const o: *align(1) k.FILE_BASIC_INFO = @ptrCast(p);
            o.* = .{
                .CreationTime = @bitCast(clock.join(clock.fileTime(if (st.created.year != 0) st.created else st.modified))),
                .LastAccessTime = @bitCast(clock.join(clock.fileTime(if (st.accessed.year != 0) st.accessed else st.modified))),
                .LastWriteTime = @bitCast(clock.join(clock.fileTime(st.modified))),
                .ChangeTime = @bitCast(clock.join(clock.fileTime(if (st.changed.year != 0) st.changed else st.modified))),
                .FileAttributes = attrsOf(st.attrs, st.is_dir),
            };
        },
        FileStandardInfo => {
            if (size < @sizeOf(k.FILE_STANDARD_INFO)) return kern.failWith(E.BAD_LENGTH);
            if (!statOf(f, &st)) return 0;
            const o: *align(1) k.FILE_STANDARD_INFO = @ptrCast(p);
            o.* = .{
                .AllocationSize = @intCast(st.blocks * 512),
                .EndOfFile = @intCast(st.file_size),
                .NumberOfLinks = @max(1, st.links),
                .DeletePending = @intFromBool(f.delete_on_close),
                .Directory = @intFromBool(st.is_dir),
            };
        },
        FileNameInfo => {
            // the path without its drive, as Windows gives it:
            if (size < 4) return kern.failWith(E.BAD_LENGTH);
            const path = if (f.path.len > 2 and f.path[1] == ':') f.path[2..] else f.path;
            const n = kern.wideLen(path);
            const o: [*]align(1) u32 = @ptrCast(p);
            o[0] = @intCast(n * 2);
            const room = (size - 4) / 2;
            var wb: [kern.max_path + 1]u16 = undefined;
            const got = zdos.win32.toWide(path, &wb);
            const dst: [*]align(1) u16 = @ptrCast(@as([*]u8, @ptrCast(p)) + 4);
            for (0..@min(got, room)) |i| dst[i] = wb[i];
            if (n > room) return kern.failWith(E.MORE_DATA);
        },
        FileAttributeTagInfo => {
            if (size < 8) return kern.failWith(E.BAD_LENGTH);
            if (!statOf(f, &st)) return 0;
            const o: [*]align(1) u32 = @ptrCast(p);
            o[0] = attrsOf(st.attrs, st.is_dir);
            o[1] = 0; // no reparse tag
        },
        else => return kern.failWith(E.INVALID_PARAMETER),
    }
    return 1;
}

pub fn SetFileInformationByHandle(h: HANDLE, class: DWORD, in: ?*const anyopaque, size: DWORD) callconv(cc) BOOL {
    const f = fileOf(h) orelse return 0;
    const p = in orelse return kern.failWith(E.INVALID_PARAMETER);
    switch (class) {
        FileBasicInfo => {
            if (size < @sizeOf(k.FILE_BASIC_INFO)) return kern.failWith(E.BAD_LENGTH);
            const b: *align(1) const k.FILE_BASIC_INFO = @ptrCast(p);
            if (b.LastWriteTime > 0) {
                const ft = clock.split(@intCast(b.LastWriteTime));
                if (SetFileTime(h, null, null, &ft) == 0) return 0;
            }
            if (b.FileAttributes != 0 and f.path.len > 0) return setAttributes(f.path, b.FileAttributes);
        },
        FileDispositionInfo, FileDispositionInfoEx => {
            if (size < 1) return kern.failWith(E.BAD_LENGTH);
            const v = @as([*]const u8, @ptrCast(p))[0];
            // Ex: its flags, bit 0 delete:
            f.delete_on_close = if (class == FileDispositionInfo) v != 0 else v & 1 != 0;
        },
        FileEndOfFileInfo => {
            if (size < 8) return kern.failWith(E.BAD_LENGTH);
            const len: *align(1) const i64 = @ptrCast(p);
            if (f.fd < 0 or len.* < 0) return kern.failWith(E.ACCESS_DENIED);
            return if (F().set_size(f.fd, @intCast(len.*))) 1 else kern.fail();
        },
        FileRenameInfo => {
            // ReplaceIfExists (a BOOLEAN, padded), RootDirectory,
            // FileNameLength in bytes, FileName:
            const hdr = @sizeOf(usize) * 2 + 4;
            if (size < hdr or f.path.len == 0) return kern.failWith(E.INVALID_PARAMETER);
            const bytes: [*]const u8 = @ptrCast(p);
            const replace = bytes[0] != 0;
            const len: u32 = @as(*align(1) const u32, @ptrCast(bytes + @sizeOf(usize) * 2)).*;
            if (hdr + len > size) return kern.failWith(E.INVALID_PARAMETER);
            const name: [*]align(1) const u16 = @ptrCast(bytes + hdr);
            var wb: [kern.max_path]u16 = undefined;
            const units = @min(len / 2, wb.len - 1);
            for (0..units) |i| wb[i] = name[i];
            wb[units] = 0;
            var nb: [kern.max_path]u8 = undefined;
            const to = kern.pathW(@ptrCast(&wb), &nb) orelse return kern.failWith(E.INVALID_PARAMETER);
            // MOVEFILE_REPLACE_EXISTING:
            if (move(f.path, to, if (replace) 1 else 0) == 0) return 0;
            const moved = a.dupe(u8, to) catch return 1;
            a.free(f.path);
            f.path = moved;
        },
        else => return kern.failWith(E.INVALID_PARAMETER),
    }
    return 1;
}

// I/O ON AN OVERLAPPED: reads and writes are done when they return;
// a watch (ReadDirectoryChangesW) may still be pending
const STATUS_PENDING: usize = 0x103;

pub fn GetOverlappedResult(h: HANDLE, ov: *k.OVERLAPPED, bytes: *DWORD, wait: BOOL) callconv(cc) BOOL {
    if (ov.Internal == STATUS_PENDING) {
        if (wait == 0) return kern.failWith(E.IO_INCOMPLETE);
        _ = sync.WaitForSingleObject(if (ov.hEvent != 0) ov.hEvent else h, 0xFFFFFFFF);
        if (ov.Internal == STATUS_PENDING) return kern.failWith(E.IO_INCOMPLETE);
    }
    bytes.* = @truncate(ov.InternalHigh);
    if (ov.Internal != 0) return kern.failWith(E.OPERATION_ABORTED);
    return 1;
}

// DOS DEVICE NAMES: each drive a volume of its own, the COM ports;
// none: all of them, each ending in 0, a 0 after the last
pub fn QueryDosDeviceW(name: CW, out: ?[*]u16, cap: DWORD) callconv(cc) DWORD {
    const o = out orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    var tb: [8]u8 = undefined;
    if (name) |n| {
        const dev = zdos.win32.fromWide(n, -1, &tb);
        var vb: [64]u8 = undefined;
        const target = deviceTarget(dev, &vb) orelse return @intCast(kern.failWith(E.FILE_NOT_FOUND));
        const need = kern.wideLen(target) + 2;
        if (need > cap) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
        const got = zdos.win32.toWide(target, o[0..cap]);
        o[got] = 0;
        o[got + 1] = 0;
        return @intCast(got + 2);
    }
    var n: usize = 0;
    var names: [32][5]u8 = undefined;
    var count: usize = 0;
    const mask = GetLogicalDrives();
    for (0..26) |i| if (mask & (@as(u32, 1) << @intCast(i)) != 0) {
        names[count] = .{ @intCast('A' + i), ':', 0, 0, 0 };
        count += 1;
    };
    for (1..5) |i| {
        names[count] = .{ 'C', 'O', 'M', @intCast('0' + i), 0 };
        count += 1;
    }
    for (names[0..count]) |*nm| {
        const s = std.mem.sliceTo(nm, 0);
        if (n + s.len + 2 > cap) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
        for (s) |c| {
            o[n] = c;
            n += 1;
        }
        o[n] = 0;
        n += 1;
    }
    o[n] = 0;
    return @intCast(n + 1);
}

fn deviceTarget(dev: []const u8, buf: []u8) ?[]const u8 {
    if (dev.len == 2 and dev[1] == ':' and std.ascii.isAlphabetic(dev[0])) {
        const i = std.ascii.toUpper(dev[0]) - 'A';
        if (GetLogicalDrives() & (@as(u32, 1) << @intCast(i)) == 0) return null;
        return std.fmt.bufPrint(buf, "\\Device\\HarddiskVolume{d}", .{i + 1}) catch null;
    }
    if (dev.len == 4 and std.ascii.startsWithIgnoreCase(dev, "COM") and dev[3] >= '1' and dev[3] <= '9')
        return std.fmt.bufPrint(buf, "\\Device\\Serial{c}", .{dev[3] - 1}) catch null;
    return null;
}

// A FORMS of the file calls: their W ones, the text as UTF-16

pub fn CreateFileMappingA(h: HANDLE, sa: SA, protect: DWORD, high: DWORD, low: DWORD, name: CA) callconv(cc) HANDLE {
    var wb: [256]u16 = undefined;
    return CreateFileMappingW(h, sa, protect, high, low, wideZ(name, &wb));
}

pub fn GetVolumeInformationA(root: CA, label: ?[*]u8, label_cap: DWORD, serial: ?*DWORD, max_name: ?*DWORD, flags: ?*DWORD, fs: ?[*]u8, fs_cap: DWORD) callconv(cc) BOOL {
    var rb: [kern.max_path]u16 = undefined;
    var lb: [64]u16 = undefined;
    var fb: [32]u16 = undefined;
    if (GetVolumeInformationW(wideZ(root, &rb), &lb, lb.len, serial, max_name, flags, &fb, fb.len) == 0) return 0;
    if (label) |l| if (!narrowOut(&lb, l, label_cap)) return kern.failWith(E.MORE_DATA);
    if (fs) |x| if (!narrowOut(&fb, x, fs_cap)) return kern.failWith(E.MORE_DATA);
    return 1;
}

// "A:\", "C:\" ... each ending in 0: ASCII, as the W ones
pub fn GetLogicalDriveStringsA(cap: DWORD, out: ?[*]u8) callconv(cc) DWORD {
    var wb: [26 * 4 + 1]u16 = undefined;
    const n = GetLogicalDriveStringsW(wb.len, &wb);
    if (n == 0 or n > wb.len) return n;
    if (out == null or n + 1 > cap) return n + 1;
    for (0..n + 1) |i| out.?[i] = @truncate(wb[i]);
    return n;
}

pub fn GetTempFileNameA(dir: CA, prefix: CA, unique: u32, out: ?[*]u8) callconv(cc) u32 {
    var db: [kern.max_path]u16 = undefined;
    var pb: [16]u16 = undefined;
    var ob: [kern.max_path]u16 = undefined;
    const r = GetTempFileNameW(wideZ(dir, &db), wideZ(prefix, &pb), unique, &ob);
    if (r == 0) return 0;
    // MAX_PATH bytes, as the caller's buffer must hold:
    if (out) |o| if (!narrowOut(&ob, o, 260)) return @intCast(kern.failWith(E.BUFFER_OVERFLOW));
    return r;
}

// An A string, 0-ended, in buf (null stays null)
pub fn wideZ(p: CA, buf: []u16) CW {
    const s = std.mem.span(p orelse return null);
    const n = zdos.win32.toWide(s, buf[0 .. buf.len - 1]);
    buf[n] = 0;
    return @ptrCast(buf.ptr);
}

// A 0-ended W string as UTF-8 into cap bytes with its 0; false: no room
pub fn narrowOut(wsrc: []const u16, out: [*]u8, cap: DWORD) bool {
    const len = std.mem.indexOfScalar(u16, wsrc, 0) orelse wsrc.len;
    var ub: [kern.max_path * 3]u8 = undefined;
    const n = std.unicode.utf16LeToUtf8(&ub, wsrc[0..len]) catch return false;
    if (n + 1 > cap) return false;
    @memcpy(out[0..n], ub[0..n]);
    out[n] = 0;
    return true;
}

// NEWER FILE CALLS, AND WHAT ZDOS HASN'T: CreateFile2 and
// CopyFile2 (Windows 8) on CreateFileW and CopyFileExW

// CREATEFILE2_EXTENDED_PARAMETERS
const CreateFile2Params = extern struct {
    dwSize: DWORD,
    dwFileAttributes: DWORD,
    dwFileFlags: DWORD,
    dwSecurityQosFlags: DWORD,
    lpSecurityAttributes: SA,
    hTemplateFile: HANDLE,
};

pub fn CreateFile2(name: CW, access: DWORD, share: DWORD, disposition: DWORD, params: ?*const anyopaque) callconv(cc) HANDLE {
    var flags: DWORD = 0;
    var sa: SA = null;
    if (params) |p| {
        const x: *align(1) const CreateFile2Params = @ptrCast(p);
        flags = x.dwFileAttributes | x.dwFileFlags;
        sa = x.lpSecurityAttributes;
    }
    return CreateFileW(name, access, share, sa, disposition, flags, 0);
}

// COPYFILE2_EXTENDED_PARAMETERS: size, flags, cancel, then the
// progress routine (not called); an HRESULT back
const CopyFile2Params = extern struct {
    dwSize: DWORD,
    dwCopyFlags: DWORD,
    pfCancel: ?*BOOL,
    pProgressRoutine: ?*anyopaque,
    pvCallbackContext: ?*anyopaque,
};

pub fn CopyFile2(from: CW, to: CW, params: ?*const anyopaque) callconv(cc) i32 {
    var flags: DWORD = 0;
    var cancel: ?*BOOL = null;
    if (params) |p| {
        const x: *align(1) const CopyFile2Params = @ptrCast(p);
        flags = x.dwCopyFlags;
        cancel = x.pfCancel;
    }
    if (CopyFileExW(from, to, null, null, cancel, flags) != 0) return 0; // S_OK
    // HRESULT_FROM_WIN32:
    const e: u32 = kern.self().last_error;
    return @bitCast(0x80070000 | (e & 0xFFFF));
}

// The template folder's attributes aren't copied
pub fn CreateDirectoryExW(_: CW, name: CW, sa: SA) callconv(cc) BOOL {
    return CreateDirectoryW(name, sa);
}

pub fn CreateDirectoryExA(_: CA, name: CA, sa: SA) callconv(cc) BOOL {
    return CreateDirectoryA(name, sa);
}

pub fn GetVolumePathNameA(name: CA, out: ?[*]u8, cap: DWORD) callconv(cc) BOOL {
    var nb: [kern.max_path]u16 = undefined;
    var wb: [8]u16 = undefined;
    if (GetVolumePathNameW(wideZ(name, &nb), &wb, wb.len) == 0) return 0;
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    // ERROR_FILENAME_EXCED_RANGE:
    if (!narrowOut(&wb, o, cap)) return kern.failWith(206);
    return 1;
}

// The drive's root ("C:\") of a path
pub fn GetVolumePathNameW(name: CW, out: ?[*]u16, cap: DWORD) callconv(cc) BOOL {
    var full: [kern.max_path]u16 = undefined;
    const n = GetFullPathNameW(name, full.len, &full, null);
    if (n == 0 or n >= full.len) return 0;
    if (n < 2 or full[1] != ':') return kern.failWith(E.INVALID_PARAMETER);
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    if (cap < 4) return kern.failWith(206); // ERROR_FILENAME_EXCED_RANGE
    o[0] = full[0];
    o[1] = ':';
    o[2] = '\\';
    o[3] = 0;
    return 1;
}

// Named pipes: none, as on a Windows without the feature (ZDOS's
// pipes have no names)
pub fn CreateNamedPipeW(_: CW, _: DWORD, _: DWORD, _: DWORD, _: DWORD, _: DWORD, _: DWORD, _: SA) callconv(cc) HANDLE {
    kern.setError(E.NOT_SUPPORTED);
    return kern.invalid;
}

pub fn CreateNamedPipeA(_: CA, _: DWORD, _: DWORD, _: DWORD, _: DWORD, _: DWORD, _: DWORD, _: SA) callconv(cc) HANDLE {
    kern.setError(E.NOT_SUPPORTED);
    return kern.invalid;
}

// No pipe has a name, so none is there to wait for or call
pub fn WaitNamedPipeW(_: CW, _: DWORD) callconv(cc) BOOL {
    return kern.failWith(E.FILE_NOT_FOUND);
}

pub fn WaitNamedPipeA(_: CA, _: DWORD) callconv(cc) BOOL {
    return kern.failWith(E.FILE_NOT_FOUND);
}

pub fn CallNamedPipeW(_: CW, _: ?*const anyopaque, _: DWORD, _: ?*anyopaque, _: DWORD, got: ?*DWORD, _: DWORD) callconv(cc) BOOL {
    if (got) |g| g.* = 0;
    return kern.failWith(E.FILE_NOT_FOUND);
}

pub fn CallNamedPipeA(_: CA, _: ?*const anyopaque, _: DWORD, _: ?*anyopaque, _: DWORD, got: ?*DWORD, _: DWORD) callconv(cc) BOOL {
    if (got) |g| g.* = 0;
    return kern.failWith(E.FILE_NOT_FOUND);
}

// ANONYMOUS PIPES' STATE (CreatePipe's): bytes, blocking, 64 KiB
// in each direction; no message mode or PIPE_NOWAIT

fn pipeOf(h: HANDLE) ?*File {
    const f = fileOf(h) orelse return null;
    if (!f.pipe) {
        kern.setError(E.INVALID_PARAMETER);
        return null;
    }
    return f;
}

pub fn SetNamedPipeHandleState(h: HANDLE, mode: ?*const DWORD, _: ?*const DWORD, _: ?*const DWORD) callconv(cc) BOOL {
    _ = pipeOf(h) orelse return 0;
    // PIPE_READMODE_BYTE | PIPE_WAIT (0) only:
    if (mode) |m| if (m.* != 0) return kern.failWith(E.INVALID_PARAMETER);
    return 1;
}

pub fn GetNamedPipeInfo(h: HANDLE, flags: ?*DWORD, out_size: ?*DWORD, in_size: ?*DWORD, max: ?*DWORD) callconv(cc) BOOL {
    _ = pipeOf(h) orelse return 0;
    if (flags) |f| f.* = 0; // PIPE_TYPE_BYTE, the client end
    if (out_size) |o| o.* = 65536;
    if (in_size) |i| i.* = 65536;
    if (max) |m| m.* = 1;
    return 1;
}

pub fn GetNamedPipeHandleStateW(h: HANDLE, state: ?*DWORD, count: ?*DWORD, _: ?*DWORD, _: ?*DWORD, user: ?[*]u16, cap: DWORD) callconv(cc) BOOL {
    _ = pipeOf(h) orelse return 0;
    if (state) |s| s.* = 0; // PIPE_WAIT, PIPE_READMODE_BYTE
    if (count) |c| c.* = 1;
    if (user) |u| if (cap > 0) {
        u[0] = 0;
    };
    return 1;
}

pub fn GetNamedPipeHandleStateA(h: HANDLE, state: ?*DWORD, count: ?*DWORD, coll: ?*DWORD, timeout: ?*DWORD, user: ?[*]u8, cap: DWORD) callconv(cc) BOOL {
    if (GetNamedPipeHandleStateW(h, state, count, coll, timeout, null, 0) == 0) return 0;
    if (user) |u| if (cap > 0) {
        u[0] = 0;
    };
    return 1;
}

pub fn ConnectNamedPipe(_: HANDLE, _: ?*k.OVERLAPPED) callconv(cc) BOOL {
    return kern.failWith(E.INVALID_HANDLE);
}

pub fn DisconnectNamedPipe(_: HANDLE) callconv(cc) BOOL {
    return kern.failWith(E.INVALID_HANDLE);
}

// No links on ZDOS's file systems: refused as Windows refuses a
// program without the privilege, which then copies
pub fn CreateSymbolicLinkW(_: CW, _: CW, _: DWORD) callconv(cc) u8 {
    kern.setError(1314); // ERROR_PRIVILEGE_NOT_HELD
    return 0;
}

// Handles aren't inherited on ZDOS: nothing to set
pub fn SetHandleInformation(_: HANDLE, _: DWORD, _: DWORD) callconv(cc) BOOL {
    return 1;
}

// A FORMS AND MAPPINGS BY NAME

pub fn OpenFileMappingA(_: DWORD, _: BOOL, name: CA) callconv(cc) HANDLE {
    const n = std.mem.span(name orelse return @intCast(kern.failWith(E.INVALID_PARAMETER)));
    return kern.findNamed(.mapping, n) orelse {
        kern.setError(E.FILE_NOT_FOUND);
        return 0;
    };
}

// SearchPathW's, the found path in UTF-8 (its length without the 0;
// too small a buffer: the size wanted, 0 included)
pub fn SearchPathA(dirs: CA, name: CA, ext: CA, cap: DWORD, out: ?[*]u8, part: ?*?[*]u8) callconv(cc) DWORD {
    var db: [2048]u16 = undefined;
    var nb: [kern.max_path]u16 = undefined;
    var eb: [32]u16 = undefined;
    const wide = struct {
        fn f(p: CA, buf: []u16) ?[*:0]const u16 {
            const t = std.mem.span(p orelse return null);
            const n = zdos.win32.toWide(t, buf[0 .. buf.len - 1]);
            buf[n] = 0;
            return @ptrCast(buf.ptr);
        }
    }.f;
    var found: [kern.max_path]u16 = undefined;
    const n = SearchPathW(wide(dirs, &db), wide(name, &nb), wide(ext, &eb), found.len, &found, null);
    if (n == 0 or n >= found.len) return 0;
    var pb: [kern.max_path * 3]u8 = undefined;
    const path = zdos.win32.fromWide(&found, @intCast(n), &pb);
    const r = kern.outA(path, out, cap);
    if (r < cap) if (part) |p| {
        const cut = if (std.mem.lastIndexOfScalar(u8, path, '\\')) |i| i + 1 else 0;
        p.* = out.? + cut;
    };
    return r;
}

// FindExInfoStandard / Basic alike; search ops ignored
pub fn FindFirstFileExA(name: CA, _: i32, out: *k.WIN32_FIND_DATAA, _: i32, _: ?*anyopaque, _: DWORD) callconv(cc) HANDLE {
    return FindFirstFileA(name, out);
}

// The drive's label (root "X:\\", null: the current drive), where its
// file system keeps one
fn setLabel(root: ?[]const u8, label: []const u8) BOOL {
    var cb: [kern.max_path]u8 = undefined;
    const r = root orelse (fullPath(".", &cb) orelse return 0);
    if (r.len < 2 or r[1] != ':' or !std.ascii.isAlphabetic(r[0])) return kern.failWith(E.INVALID_PARAMETER);
    const letter = std.ascii.toUpper(r[0]);
    if (!kern.api().drives.set_label(letter, label.ptr, label.len)) return kern.failWith(E.ACCESS_DENIED);
    return 1;
}

pub fn SetVolumeLabelW(root: CW, label: CW) callconv(cc) BOOL {
    var rb: [kern.max_path]u8 = undefined;
    var lb: [64]u8 = undefined;
    const r: ?[]const u8 = if (root) |p| zdos.win32.fromWide(p, -1, &rb) else null;
    const l: []const u8 = if (label) |p| zdos.win32.fromWide(p, -1, &lb) else "";
    return setLabel(r, l);
}

pub fn SetVolumeLabelA(root: CA, label: CA) callconv(cc) BOOL {
    const r: ?[]const u8 = if (root) |p| std.mem.span(p) else null;
    const l: []const u8 = if (label) |p| std.mem.span(p) else "";
    return setLabel(r, l);
}

// I/O WITH COMPLETION ROUTINES: done at once, the routine queued for
// the thread's next alertable wait (ZDOS's I/O is synchronous)

const apc = @import("apc.zig");

fn completeLater(ok: BOOL, n: DWORD, o: *k.OVERLAPPED, routine: ?apc.COMPLETION) BOOL {
    if (ok == 0) return 0;
    o.Internal = 0;
    o.InternalHigh = n;
    if (routine) |r| if (!apc.queueIo(r, 0, n, o)) return kern.failWith(E.NOT_ENOUGH_MEMORY);
    return 1;
}

pub fn ReadFileEx(h: HANDLE, buf: ?*anyopaque, len: DWORD, o: ?*k.OVERLAPPED, routine: ?apc.COMPLETION) callconv(cc) BOOL {
    const ov = o orelse return kern.failWith(E.INVALID_PARAMETER);
    var n: DWORD = 0;
    return completeLater(ReadFile(h, buf, len, &n, ov), n, ov, routine);
}

pub fn WriteFileEx(h: HANDLE, buf: ?*const anyopaque, len: DWORD, o: ?*k.OVERLAPPED, routine: ?apc.COMPLETION) callconv(cc) BOOL {
    const ov = o orelse return kern.failWith(E.INVALID_PARAMETER);
    var n: DWORD = 0;
    return completeLater(WriteFile(h, buf, len, &n, ov), n, ov, routine);
}

// Nothing waits half done to be cancelled
pub fn CancelSynchronousIo(_: HANDLE) callconv(cc) BOOL {
    return kern.failWith(E.NOT_FOUND);
}

// The same file opened again, as the new access and flags say
pub fn ReOpenFile(h: HANDLE, access: DWORD, share: DWORD, flags: DWORD) callconv(cc) HANDLE {
    const f = fileOf(h) orelse return kern.invalid;
    if (f.path.len == 0) {
        kern.setError(E.INVALID_PARAMETER);
        return kern.invalid;
    }
    var w: [kern.max_path]u16 = undefined;
    _ = zdos.win32.toWide(f.path, &w);
    // OPEN_EXISTING:
    return CreateFileW(@ptrCast(&w), access, share, null, 3, flags, 0);
}

// Files' data is all valid (ZDOS writes zeros where it grew)
pub fn SetFileValidData(h: HANDLE, len: i64) callconv(cc) BOOL {
    var size: i64 = 0;
    if (GetFileSizeEx(h, &size) == 0) return 0;
    if (len < 0 or len > size) return kern.failWith(E.INVALID_PARAMETER);
    return 1;
}

// PIPES' ENDS: one process at both (anonymous pipes); a transaction
// is a write, then a read
pub fn TransactNamedPipe(h: HANDLE, in: ?*const anyopaque, in_len: DWORD, out: ?*anyopaque, out_len: DWORD, got: ?*DWORD, o: ?*k.OVERLAPPED) callconv(cc) BOOL {
    _ = pipeOf(h) orelse return 0;
    var put: DWORD = 0;
    if (WriteFile(h, in, in_len, &put, null) == 0) return 0;
    var n: DWORD = 0;
    const ok = ReadFile(h, out, out_len, &n, null);
    if (got) |g| g.* = n;
    if (o) |ov| {
        ov.Internal = 0;
        ov.InternalHigh = n;
    }
    return ok;
}

fn pipeEnd(h: HANDLE, out: ?*u32) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    _ = pipeOf(h) orelse return 0;
    o.* = @import("threads.zig").GetCurrentProcessId();
    return 1;
}

pub fn GetNamedPipeServerProcessId(h: HANDLE, out: ?*u32) callconv(cc) BOOL {
    return pipeEnd(h, out);
}

pub fn GetNamedPipeClientProcessId(h: HANDLE, out: ?*u32) callconv(cc) BOOL {
    return pipeEnd(h, out);
}

// A handle reading nothing, writing to nowhere (NUL's; mailslots')
pub fn nulHandle() HANDLE {
    const f = a.create(File) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return kern.invalid;
    };
    f.* = .{ .fd = -2 };
    const h = kern.newHandle(.file, f, closeFile);
    return if (h == 0) kern.invalid else h;
}

// Another of the console's screen buffers (CreateConsoleScreenBuffer)
pub fn consoleHandle(screen: u8) HANDLE {
    const f = a.create(File) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return kern.invalid;
    };
    f.* = .{ .fd = std_out, .console = true, .screen = screen };
    const h = kern.newHandle(.file, f, closeFile);
    return if (h == 0) kern.invalid else h;
}
