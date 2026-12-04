// THREADS AND PROCESSES: threads on the program's C runtime (its
// errno, TLS, keys) or, in a Zig program, on ZDOS's own; processes
// as ZDOS tasks; TLS and FLS slots in the thread's state
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const kern = @import("../kernel.zig");
const teb = @import("teb.zig");
const sync = @import("sync.zig");
const files = @import("files.zig");
const clock = @import("clock.zig");
const program = @import("program.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const SA = ?*const k.SECURITY_ATTRIBUTES;

const STILL_ACTIVE: DWORD = 259;
const CREATE_SUSPENDED: DWORD = 0x4;

fn me() u32 {
    return kern.api().tasks.id();
}

// The program's id: its first thread's, the one KERNEL met first
var pid: u32 = 0;

fn processId() u32 {
    if (pid == 0) pid = me();
    return pid;
}

// A THREAD: what it runs, whether it ended; alive while a handle
// or the thread itself holds it

pub const ThreadObj = struct {
    id: u32 = 0,
    done: bool = false,
    code: DWORD = STILL_ACTIVE,
    start: ?k.THREAD_START = null,
    arg: ?*anyopaque = null,
    suspended: std.atomic.Value(u32) = .init(0),
    refs: std.atomic.Value(u32) = .init(1),
};

var lock: kern.Lock = .{};
var running: std.AutoHashMapUnmanaged(u32, *ThreadObj) = .empty;

fn release(t: *ThreadObj) void {
    if (t.refs.fetchSub(1, .acq_rel) != 1) return;
    a.destroy(t);
}

fn closeThread(p: *anyopaque) void {
    release(@ptrCast(@alignCast(p)));
}

pub fn isDone(p: *anyopaque) bool {
    return @as(*ThreadObj, @ptrCast(@alignCast(p))).done;
}

fn finish(t: *ThreadObj, code: DWORD) void {
    lock.take();
    _ = running.remove(t.id);
    lock.give();
    t.code = code;
    @atomicStore(bool, &t.done, true, .release);
    sync.changed();
    release(t);
}

fn run(t: *ThreadObj) DWORD {
    t.id = me();
    lock.take();
    running.put(a, t.id, t) catch {};
    lock.give();
    while (t.suspended.load(.acquire) != 0) _ = kern.api().threads.futex_wait(&t.suspended.raw, 1, -1, 0xFFFFFFFF);
    teb.attach(); // a Windows program's thread: its block
    const code = t.start.?(t.arg);
    finish(t, code);
    // KERNEL's state of the thread: FLS callbacks, then gone:
    if (zdos.runtime == null) {
        ended(kern.self());
        kern.forget(t.id);
    }
    return code;
}

fn cStart(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
    _ = run(@ptrCast(@alignCast(arg.?)));
    return null;
}

fn zigStart(arg: ?*anyopaque) callconv(abi.cc) usize {
    return run(@ptrCast(@alignCast(arg.?)));
}

pub fn CreateThread(_: SA, stack: usize, start: k.THREAD_START, arg: ?*anyopaque, flags: DWORD, tid: ?*DWORD) callconv(cc) HANDLE {
    const t = a.create(ThreadObj) catch return @intCast(kern.failWith(E.NOT_ENOUGH_MEMORY));
    t.* = .{ .start = start, .arg = arg };
    t.refs.store(2, .monotonic); // the handle's and the thread's
    if (flags & CREATE_SUSPENDED != 0) t.suspended.store(1, .monotonic);
    const h = kern.newHandle(.thread, t, closeThread);
    if (h == 0) {
        a.destroy(t);
        return 0;
    }
    var id: u32 = 0;
    if (zdos.runtime) |rt| {
        if (rt.thread_create(&id, null, &cStart, t) != 0) id = 0;
    } else {
        const r = kern.api().threads.create(&zigStart, t, stack, -1);
        id = if (r < 0) 0 else @intCast(r);
    }
    if (id == 0) {
        release(t);
        _ = kern.CloseHandle(h);
        return @intCast(kern.failWith(E.NOT_ENOUGH_MEMORY));
    }
    // nobody joins it: it goes when it ends:
    _ = kern.api().threads.detach(id);
    if (tid) |p| p.* = id;
    return h;
}

pub fn ExitThread(code: DWORD) callconv(cc) noreturn {
    lock.take();
    const t = running.get(me());
    lock.give();
    if (t) |obj| finish(obj, code);
    if (zdos.runtime) |rt| rt.thread_exit(null);
    ended(kern.self());
    kern.forget(me());
    kern.api().threads.exit(code);
}

// A handle for the calling thread (DuplicateHandle of GetCurrentThread)
pub fn realCurrent() HANDLE {
    const id = me();
    lock.take();
    var t = running.get(id);
    if (t) |obj| _ = obj.refs.fetchAdd(1, .monotonic);
    lock.give();
    if (t == null) {
        // not one of KERNEL's (the main thread): its record from now on:
        const obj = a.create(ThreadObj) catch return 0;
        obj.* = .{ .id = id };
        _ = obj.refs.fetchAdd(1, .monotonic); // the map's
        lock.take();
        running.put(a, id, obj) catch {};
        lock.give();
        t = obj;
    }
    return kern.newHandle(.thread, t.?, closeThread);
}

pub fn GetCurrentThread() callconv(cc) HANDLE {
    return kern.current_thread;
}

pub fn GetCurrentThreadId() callconv(cc) DWORD {
    return me();
}

fn threadOf(h: HANDLE) ?*ThreadObj {
    return kern.get(ThreadObj, h, .thread);
}

pub fn GetThreadId(h: HANDLE) callconv(cc) DWORD {
    if (h == kern.current_thread) return me();
    const t = threadOf(h) orelse return 0;
    return t.id;
}

pub fn GetExitCodeThread(h: HANDLE, out: *DWORD) callconv(cc) BOOL {
    if (h == kern.current_thread) {
        out.* = STILL_ACTIVE;
        return 1;
    }
    const t = threadOf(h) orelse return 0;
    out.* = if (@atomicLoad(bool, &t.done, .acquire)) t.code else STILL_ACTIVE;
    return 1;
}

pub fn ResumeThread(h: HANDLE) callconv(cc) DWORD {
    const t = threadOf(h) orelse return 0xFFFFFFFF;
    const was = t.suspended.swap(0, .release);
    if (was != 0) _ = kern.api().threads.futex_wake(&t.suspended.raw, 1, 0xFFFFFFFF);
    return was;
}

pub fn SuspendThread(_: HANDLE) callconv(cc) DWORD {
    kern.setError(E.NOT_SUPPORTED);
    return 0xFFFFFFFF;
}

pub fn TerminateThread(_: HANDLE, _: DWORD) callconv(cc) BOOL {
    return kern.failWith(E.NOT_SUPPORTED);
}

// Windows' priorities are hints here: kept, not applied
pub fn SetThreadPriority(_: HANDLE, _: i32) callconv(cc) BOOL {
    return 1;
}

pub fn GetThreadPriority(_: HANDLE) callconv(cc) i32 {
    return 0; // THREAD_PRIORITY_NORMAL
}

fn allCores() usize {
    const n = kern.api().cores.count();
    return if (n >= @bitSizeOf(usize)) std.math.maxInt(usize) else (@as(usize, 1) << @intCast(n)) - 1;
}

pub fn SetThreadAffinityMask(_: HANDLE, _: usize) callconv(cc) usize {
    return allCores(); // the old mask: all of them
}

pub fn SwitchToThread() callconv(cc) BOOL {
    kern.api().tasks.yield();
    return 1;
}

// Every task in one pass (tasks.list_all; one at a time
// before ZDOS 0.4), in memory of a; null: out of memory
fn allTasks() ?[]abi.TaskInfo {
    var room: u32 = 64;
    while (true) {
        const buf = a.alloc(abi.TaskInfo, room) catch return null;
        var n = kern.api().tasks.list_all(buf.ptr, room);
        if (n == 0) {
            // an older ZDOS (the caller is a task, never none):
            while (n < room) : (n += 1) {
                if (!kern.api().tasks.info(n, &buf[n])) break;
            } else n += 1; // full: grow
        }
        if (n <= room) {
            if (a.resize(buf, n)) return buf[0..n];
            defer a.free(buf);
            return a.dupe(abi.TaskInfo, buf[0..n]) catch null;
        }
        a.free(buf);
        room = n + n / 4 + 8; // tasks may start meanwhile
    }
}

fn cpuTime(user: *k.FILETIME, kernel: *k.FILETIME, id: u32) void {
    user.* = .{};
    kernel.* = .{};
    const list = allTasks() orelse return;
    defer a.free(list);
    for (list) |info| {
        if (info.id == id) {
            user.* = clock.split(info.cpu_ms * 10_000);
            return;
        }
    }
}

pub fn GetThreadTimes(h: HANDLE, created: *k.FILETIME, exited: *k.FILETIME, kernel: *k.FILETIME, user: *k.FILETIME) callconv(cc) BOOL {
    created.* = .{};
    exited.* = .{};
    cpuTime(user, kernel, GetThreadId(h));
    return 1;
}

// PROCESSES: ZDOS tasks; the current one is the pseudo-handle -1

const ProcessObj = struct { id: u32, ended: bool = false, code: u32 = STILL_ACTIVE };

fn closeProcess(p: *anyopaque) void {
    a.destroy(@as(*ProcessObj, @ptrCast(@alignCast(p))));
}

pub fn processIdOf(p: *anyopaque) u32 {
    return @as(*ProcessObj, @ptrCast(@alignCast(p))).id;
}

pub fn processEnded(p: *anyopaque) bool {
    const o: *ProcessObj = @ptrCast(@alignCast(p));
    if (o.ended) return true;
    var code: u8 = 0;
    if (!kern.api().tasks.ended(o.id, &code)) return false;
    o.ended = true;
    o.code = code;
    return true;
}

fn processHandle(id: u32) HANDLE {
    const o = a.create(ProcessObj) catch return @intCast(kern.failWith(E.NOT_ENOUGH_MEMORY));
    o.* = .{ .id = id };
    return kern.newHandle(.process, o, closeProcess);
}

pub fn GetCurrentProcess() callconv(cc) HANDLE {
    return kern.current_process;
}

pub fn GetCurrentProcessId() callconv(cc) DWORD {
    return processId();
}

pub fn GetProcessId(h: HANDLE) callconv(cc) DWORD {
    if (h == kern.current_process) return processId();
    const o = kern.get(ProcessObj, h, .process) orelse return 0;
    return o.id;
}

pub fn GetProcessAffinityMask(_: HANDLE, process: *usize, system: *usize) callconv(cc) BOOL {
    process.* = allCores();
    system.* = allCores();
    return 1;
}

pub fn SetProcessAffinityMask(_: HANDLE, _: usize) callconv(cc) BOOL {
    return 1;
}

pub fn GetProcessTimes(_: HANDLE, created: *k.FILETIME, exited: *k.FILETIME, kernel: *k.FILETIME, user: *k.FILETIME) callconv(cc) BOOL {
    created.* = .{};
    exited.* = .{};
    cpuTime(user, kernel, processId());
    return 1;
}

pub fn SetPriorityClass(_: HANDLE, _: DWORD) callconv(cc) BOOL {
    return 1;
}

pub fn GetPriorityClass(_: HANDLE) callconv(cc) DWORD {
    return 0x20; // NORMAL_PRIORITY_CLASS
}

pub fn GetProcessWorkingSetSize(_: HANDLE, min: *usize, max: *usize) callconv(cc) BOOL {
    min.* = 200 * 1024;
    max.* = 1380 * 1024;
    return 1;
}

pub fn SetProcessDEPPolicy(_: DWORD) callconv(cc) BOOL {
    return 1;
}

pub fn K32GetProcessMemoryInfo(_: HANDLE, _: ?*anyopaque, _: DWORD) callconv(cc) BOOL {
    return kern.failWith(E.NOT_SUPPORTED);
}

pub fn OpenProcess(_: DWORD, _: BOOL, id: DWORD) callconv(cc) HANDLE {
    if (id == processId()) return kern.current_process;
    return processHandle(id);
}

pub fn TerminateProcess(h: HANDLE, code: u32) callconv(cc) BOOL {
    if (h == kern.current_process) kern.api().programs.exit(@truncate(code));
    const o = kern.get(ProcessObj, h, .process) orelse return 0;
    return if (kern.api().signals.send(o.id, abi.Signal.kill)) 1 else kern.fail();
}

pub fn GetExitCodeProcess(h: HANDLE, out: *DWORD) callconv(cc) BOOL {
    if (h == kern.current_process) {
        out.* = STILL_ACTIVE;
        return 1;
    }
    const o = kern.get(ProcessObj, h, .process) orelse return 0;
    out.* = if (processEnded(o)) o.code else STILL_ACTIVE;
    return 1;
}

pub fn ExitProcess(code: u32) callconv(cc) noreturn {
    kern.api().programs.exit(@truncate(code));
}

// CREATING PROCESSES: the program the command line's first word
// names (or the application name), the rest its arguments

fn firstWord(line: []const u8) struct { word: []const u8, rest: []const u8 } {
    const s = std.mem.trimLeft(u8, line, " \t");
    if (s.len > 0 and s[0] == '"') {
        const end = std.mem.indexOfScalarPos(u8, s, 1, '"') orelse s.len;
        return .{ .word = s[1..end], .rest = std.mem.trimLeft(u8, s[@min(end + 1, s.len)..], " \t") };
    }
    const end = std.mem.indexOfAny(u8, s, " \t") orelse s.len;
    return .{ .word = s[0..end], .rest = std.mem.trimLeft(u8, s[end..], " \t") };
}

const STARTF_USESTDHANDLES: DWORD = 0x100;
const CREATE_UNICODE_ENVIRONMENT: DWORD = 0x400;
const DETACHED_PROCESS: DWORD = 0x8;
const CREATE_NEW_CONSOLE: DWORD = 0x10;
const CREATE_NO_WINDOW: DWORD = 0x08000000;

// This program a text one (it has a console), found once
var caller_text: ?bool = null;

fn callerText() bool {
    if (caller_text) |t| return t;
    var b: [kern.max_path]u8 = undefined;
    const p = program.modulePath(program.program_module, &b) orelse return false;
    const t = zdos.winexec.isText(p);
    caller_text = t;
    return t;
}

fn streamOf(h: HANDLE) i32 {
    const f = files.fileOf(h) orelse return abi.SpawnOptions.no_stream;
    return switch (f.fd) {
        files.std_in, files.std_out, files.std_err => abi.SpawnOptions.same_stream,
        -2 => abi.SpawnOptions.nul_stream,
        else => if (f.fd >= 0) f.fd else abi.SpawnOptions.no_stream,
    };
}

fn spawn(app: ?[]const u8, line: []const u8, use_std: ?[3]HANDLE, env: ?[]const u8, dir: ?[]const u8, flags: DWORD, pi: *k.PROCESS_INFORMATION) BOOL {
    const w = firstWord(line);
    var path = app orelse w.word;
    var args = if (app != null and line.len > 0) w.rest else if (app != null) "" else w.rest;
    if (path.len == 0) return kern.failWith(E.INVALID_PARAMETER);
    // Windows' names (cmd.exe, NAME.EXE, batch files) as ZDOS's:
    var xb: zdos.winexec.Buffers = .{};
    var text = false;
    if (zdos.winexec.translate(path, args, &xb)) |c| {
        path = c.program;
        args = c.args;
        text = c.text;
    }
    // a text program from a GUI one: a console window of its own,
    // unless asked for none or its streams given:
    var cb: [2400]u8 = undefined;
    var conb: [40]u8 = undefined;
    const no_window = flags & (CREATE_NO_WINDOW | DETACHED_PROCESS) != 0;
    if (text and use_std == null and !no_window and (flags & CREATE_NEW_CONSOLE != 0 or !callerText())) {
        args = std.fmt.bufPrint(&cb, "{s} {s}", .{ path, args }) catch return kern.failWith(E.INVALID_PARAMETER);
        path = std.fmt.bufPrint(&conb, "{c}:\\APPS\\CONSOLE.APP", .{files.bootDrive()}) catch unreachable;
    }
    var opts: abi.SpawnOptions = .{ .output = abi.SpawnOptions.same_stream, .err = abi.SpawnOptions.same_stream, .input = abi.SpawnOptions.same_stream };
    if (use_std) |s| {
        opts.input = streamOf(s[0]);
        opts.output = streamOf(s[1]);
        opts.err = streamOf(s[2]);
    }
    // the child's folder: this one's while it starts:
    var saved_buf: [kern.max_path]u8 = undefined;
    var saved: ?[]const u8 = null;
    if (dir) |d| {
        const n = kern.api().files.get_cwd(&saved_buf, saved_buf.len);
        saved = saved_buf[0..@min(n, saved_buf.len)];
        if (!kern.api().files.set_cwd(d.ptr, d.len)) return kern.fail();
    }
    defer if (saved) |s| {
        _ = kern.api().files.set_cwd(s.ptr, s.len);
    };
    const id = if (env) |e|
        kern.api().tasks.spawn_env(path.ptr, path.len, args.ptr, args.len, &opts, e.ptr, e.len)
    else
        kern.api().tasks.spawn_ex(path.ptr, path.len, args.ptr, args.len, &opts);
    if (id < 0) return kern.fail();
    const uid: u32 = @intCast(id);
    pi.* = .{ .hProcess = processHandle(uid), .hThread = threadStub(uid), .dwProcessId = uid, .dwThreadId = uid };
    return 1;
}

// A child's first thread: a handle that only names it
fn threadStub(id: u32) HANDLE {
    const t = a.create(ThreadObj) catch return 0;
    t.* = .{ .id = id };
    return kern.newHandle(.thread, t, closeThread);
}

// A Windows environment block (NAME=value\0...\0\0) as ZDOS's
fn envBlock(p: ?*anyopaque, unicode: bool, buf: []u8) ?[]const u8 {
    const q = p orelse return null;
    var n: usize = 0;
    if (unicode) {
        const s: [*]const u16 = @ptrCast(@alignCast(q));
        var i: usize = 0;
        while (s[i] != 0) {
            const len = zdos.win32.wideLen(s + i);
            const part = zdos.win32.fromWide(s + i, @intCast(len), buf[n..]);
            n += part.len;
            if (n < buf.len) {
                buf[n] = 0;
                n += 1;
            }
            i += len + 1;
        }
    } else {
        const s: [*]const u8 = @ptrCast(q);
        var i: usize = 0;
        while (s[i] != 0 or s[i + 1] != 0) : (i += 1) {}
        n = @min(i + 1, buf.len);
        @memcpy(buf[0..n], s[0..n]);
    }
    return buf[0..n];
}

var env_buf: [16 * 1024]u8 = undefined;

pub fn CreateProcessW(app: ?[*:0]const u16, line: ?[*]u16, _: SA, _: SA, _: BOOL, flags: DWORD, env: ?*anyopaque, dir: ?[*:0]const u16, si: *const k.STARTUPINFOW, pi: *k.PROCESS_INFORMATION) callconv(cc) BOOL {
    var ab: [kern.max_path]u8 = undefined;
    var lb: [4096]u8 = undefined;
    var db: [kern.max_path]u8 = undefined;
    const ap = if (app) |p| zdos.win32.fromWide(p, -1, &ab) else null;
    const l = if (line) |p| zdos.win32.fromWide(@ptrCast(p), -1, &lb) else "";
    const d = if (dir) |p| zdos.win32.fromWide(p, -1, &db) else null;
    const use_std: ?[3]HANDLE = if (si.dwFlags & STARTF_USESTDHANDLES != 0) .{ si.hStdInput, si.hStdOutput, si.hStdError } else null;
    return spawn(ap, l, use_std, envBlock(env, flags & CREATE_UNICODE_ENVIRONMENT != 0, &env_buf), d, flags, pi);
}

pub fn CreateProcessA(app: ?[*:0]const u8, line: ?[*]u8, _: SA, _: SA, _: BOOL, flags: DWORD, env: ?*anyopaque, dir: ?[*:0]const u8, si: *const k.STARTUPINFOA, pi: *k.PROCESS_INFORMATION) callconv(cc) BOOL {
    const ap = if (app) |p| std.mem.span(p) else null;
    const l = if (line) |p| std.mem.span(@as([*:0]const u8, @ptrCast(p))) else "";
    const d = if (dir) |p| std.mem.span(p) else null;
    const use_std: ?[3]HANDLE = if (si.dwFlags & STARTF_USESTDHANDLES != 0) .{ si.hStdInput, si.hStdOutput, si.hStdError } else null;
    return spawn(ap, l, use_std, envBlock(env, false, &env_buf), d, flags, pi);
}

// TOOL HELP: the tasks, as processes

// Threads: this program's (KERNEL's records and the main one), then
// one for every other task; modules: this program's alone
const Snapshot = struct {
    tasks: []abi.TaskInfo,
    own: []u32, // this program's threads
    at: usize = 0,
    thread_at: usize = 0,
    module_at: usize = 0,
};

fn closeSnapshot(p: *anyopaque) void {
    const s: *Snapshot = @ptrCast(@alignCast(p));
    a.free(s.tasks);
    a.free(s.own);
    a.destroy(s);
}

pub fn CreateToolhelp32Snapshot(_: DWORD, _: DWORD) callconv(cc) HANDLE {
    const list: []abi.TaskInfo = allTasks() orelse &.{};
    var own: std.ArrayListUnmanaged(u32) = .empty;
    own.append(a, processId()) catch {};
    lock.take();
    var it = running.keyIterator();
    while (it.next()) |id| if (id.* != processId()) own.append(a, id.*) catch {};
    lock.give();
    const s = a.create(Snapshot) catch {
        a.free(list);
        own.deinit(a);
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return kern.invalid;
    };
    s.* = .{ .tasks = list, .own = own.toOwnedSlice(a) catch &.{} };
    const h = kern.newHandle(.snapshot, s, closeSnapshot);
    return if (h == 0) kern.invalid else h;
}

fn entry(h: HANDLE, out: *k.PROCESSENTRY32W, first: bool) BOOL {
    const s = kern.get(Snapshot, h, .snapshot) orelse return 0;
    if (first) s.at = 0;
    if (s.at >= s.tasks.len) return kern.failWith(E.NO_MORE_FILES);
    const t = s.tasks[s.at];
    s.at += 1;
    out.* = std.mem.zeroes(k.PROCESSENTRY32W);
    out.dwSize = @sizeOf(k.PROCESSENTRY32W);
    out.th32ProcessID = t.id;
    out.th32ParentProcessID = t.parent;
    out.cntThreads = 1;
    out.pcPriClassBase = 8;
    _ = zdos.win32.toWide(std.mem.sliceTo(&t.name, 0), &out.szExeFile);
    return 1;
}

pub fn Process32FirstW(h: HANDLE, out: *k.PROCESSENTRY32W) callconv(cc) BOOL {
    return entry(h, out, true);
}

pub fn Process32NextW(h: HANDLE, out: *k.PROCESSENTRY32W) callconv(cc) BOOL {
    return entry(h, out, false);
}

// PROCESSENTRY32: the W one's fields, the name in bytes
const PROCESSENTRY32 = extern struct {
    dwSize: DWORD,
    cntUsage: DWORD,
    th32ProcessID: DWORD,
    th32DefaultHeapID: usize,
    th32ModuleID: DWORD,
    cntThreads: DWORD,
    th32ParentProcessID: DWORD,
    pcPriClassBase: i32,
    dwFlags: DWORD,
    szExeFile: [260]u8,
};

fn entryA(h: HANDLE, out: ?*anyopaque, first: bool) BOOL {
    const o: *PROCESSENTRY32 = @ptrCast(@alignCast(out orelse return kern.failWith(E.INVALID_PARAMETER)));
    var w: k.PROCESSENTRY32W = undefined;
    if (entry(h, &w, first) == 0) return 0;
    o.* = std.mem.zeroes(PROCESSENTRY32);
    o.dwSize = @sizeOf(PROCESSENTRY32);
    o.th32ProcessID = w.th32ProcessID;
    o.th32ParentProcessID = w.th32ParentProcessID;
    o.cntThreads = w.cntThreads;
    o.pcPriClassBase = w.pcPriClassBase;
    const n = std.mem.indexOfScalar(u16, &w.szExeFile, 0) orelse w.szExeFile.len;
    _ = zdos.win32.fromWide(&w.szExeFile, @intCast(n), o.szExeFile[0 .. o.szExeFile.len - 1]);
    return 1;
}

pub fn Process32First(h: HANDLE, out: ?*anyopaque) callconv(cc) BOOL {
    return entryA(h, out, true);
}

pub fn Process32Next(h: HANDLE, out: ?*anyopaque) callconv(cc) BOOL {
    return entryA(h, out, false);
}

const THREADENTRY32 = extern struct {
    dwSize: DWORD,
    cntUsage: DWORD,
    th32ThreadID: DWORD,
    th32OwnerProcessID: DWORD,
    tpBasePri: i32,
    tpDeltaPri: i32,
    dwFlags: DWORD,
};

fn threadEntry(h: HANDLE, out: ?*anyopaque, first: bool) BOOL {
    const o: *align(1) THREADENTRY32 = @ptrCast(out orelse return kern.failWith(E.INVALID_PARAMETER));
    const s = kern.get(Snapshot, h, .snapshot) orelse return 0;
    if (first) s.thread_at = 0;
    // this program's threads, then the other tasks (not this program's):
    while (true) {
        const i = s.thread_at;
        if (i >= s.own.len + s.tasks.len) return kern.failWith(E.NO_MORE_FILES);
        s.thread_at += 1;
        var tid: u32 = undefined;
        var owner: u32 = undefined;
        if (i < s.own.len) {
            tid = s.own[i];
            owner = processId();
        } else {
            tid = s.tasks[i - s.own.len].id;
            if (std.mem.indexOfScalar(u32, s.own, tid) != null) continue;
            owner = tid;
        }
        o.* = .{ .dwSize = @sizeOf(THREADENTRY32), .cntUsage = 0, .th32ThreadID = tid, .th32OwnerProcessID = owner, .tpBasePri = 8, .tpDeltaPri = 0, .dwFlags = 0 };
        return 1;
    }
}

pub fn Thread32First(h: HANDLE, out: ?*anyopaque) callconv(cc) BOOL {
    return threadEntry(h, out, true);
}

pub fn Thread32Next(h: HANDLE, out: ?*anyopaque) callconv(cc) BOOL {
    return threadEntry(h, out, false);
}

fn ModuleEntry(comptime T: type) type {
    return extern struct {
        dwSize: DWORD,
        th32ModuleID: DWORD,
        th32ProcessID: DWORD,
        GlblcntUsage: DWORD,
        ProccntUsage: DWORD,
        modBaseAddr: ?*anyopaque,
        modBaseSize: DWORD,
        hModule: HANDLE,
        szModule: [256]T,
        szExePath: [260]T,
    };
}

fn moduleEntry(comptime T: type, h: HANDLE, out: ?*anyopaque, first: bool) BOOL {
    const M = ModuleEntry(T);
    const o: *M = @ptrCast(@alignCast(out orelse return kern.failWith(E.INVALID_PARAMETER)));
    const s = kern.get(Snapshot, h, .snapshot) orelse return 0;
    if (first) s.module_at = 0;
    var pb: [kern.max_path]u8 = undefined;
    const m = program.moduleAt(s.module_at, &pb) orelse return kern.failWith(E.NO_MORE_FILES);
    s.module_at += 1;
    o.* = std.mem.zeroes(M);
    o.dwSize = @sizeOf(M);
    o.th32ModuleID = 1;
    o.th32ProcessID = processId();
    o.GlblcntUsage = 0xFFFF;
    o.ProccntUsage = 0xFFFF;
    o.modBaseAddr = @ptrFromInt(m.handle);
    o.hModule = m.handle;
    var base = m.path;
    if (std.mem.lastIndexOfAny(u8, base, "\\/")) |i| base = base[i + 1 ..];
    if (T == u16) {
        _ = zdos.win32.toWide(base, o.szModule[0 .. o.szModule.len - 1]);
        _ = zdos.win32.toWide(m.path, o.szExePath[0 .. o.szExePath.len - 1]);
    } else {
        const nb = @min(base.len, o.szModule.len - 1);
        @memcpy(o.szModule[0..nb], base[0..nb]);
        const np = @min(m.path.len, o.szExePath.len - 1);
        @memcpy(o.szExePath[0..np], m.path[0..np]);
    }
    return 1;
}

pub fn Module32FirstW(h: HANDLE, out: ?*anyopaque) callconv(cc) BOOL {
    return moduleEntry(u16, h, out, true);
}

pub fn Module32NextW(h: HANDLE, out: ?*anyopaque) callconv(cc) BOOL {
    return moduleEntry(u16, h, out, false);
}

pub fn Module32First(h: HANDLE, out: ?*anyopaque) callconv(cc) BOOL {
    return moduleEntry(u8, h, out, true);
}

pub fn Module32Next(h: HANDLE, out: ?*anyopaque) callconv(cc) BOOL {
    return moduleEntry(u8, h, out, false);
}

// A thread of this program by its id (others': not reachable)
pub fn OpenThread(_: DWORD, _: BOOL, id: DWORD) callconv(cc) HANDLE {
    if (id == me()) return realCurrent();
    lock.take();
    const t = running.get(id);
    if (t) |obj| _ = obj.refs.fetchAdd(1, .monotonic);
    lock.give();
    const obj = t orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return kern.newHandle(.thread, obj, closeThread);
}

// DEBUGGING: no debugger; its strings go nowhere

pub fn IsDebuggerPresent() callconv(cc) BOOL {
    return 0;
}

pub fn DebugBreak() callconv(cc) void {}

// DEBUG OUTPUT: to the console (on metal also the serial port), a
// line each, after the program's name, as a debugger would show it
fn debugLine(text: []const u8) void {
    var b: [1024]u8 = undefined;
    var n: usize = 0;
    for ("[debug] ") |c| {
        b[n] = c;
        n += 1;
    }
    for (text) |c| {
        if (n + 2 >= b.len) break;
        if (c == '\r') continue;
        b[n] = c;
        n += 1;
    }
    if (n == 0 or b[n - 1] != '\n') {
        b[n] = '\n';
        n += 1;
    }
    kern.api().console.print(&b, n);
}

pub fn OutputDebugStringW(s: ?[*:0]const u16) callconv(cc) void {
    const p = s orelse return;
    var b: [1024]u8 = undefined;
    debugLine(zdos.win32.fromWide(p, -1, &b));
}

pub fn OutputDebugStringA(s: ?[*:0]const u8) callconv(cc) void {
    debugLine(std.mem.span(s orelse return));
}

// TLS AND FLS: slots of one table in each thread's state; FLS
// callbacks run when a thread ends

var slots_lock: kern.Lock = .{};
var used = std.bit_set.StaticBitSet(kern.tls_slots).initEmpty();
var callbacks: [kern.tls_slots]?k.FLS_CALLBACK = @splat(null);
const TLS_OUT_OF_INDEXES: DWORD = 0xFFFFFFFF;

fn allocSlot(cb: ?k.FLS_CALLBACK) DWORD {
    slots_lock.take();
    defer slots_lock.give();
    var it = used.iterator(.{ .kind = .unset });
    const i = it.next() orelse {
        kern.setError(E.NO_MORE_ITEMS);
        return TLS_OUT_OF_INDEXES;
    };
    used.set(i);
    callbacks[i] = cb;
    return @intCast(i);
}

fn freeSlot(i: DWORD) BOOL {
    if (i >= kern.tls_slots) return kern.failWith(E.INVALID_PARAMETER);
    slots_lock.take();
    defer slots_lock.give();
    used.unset(i);
    callbacks[i] = null;
    return 1;
}

pub fn TlsAlloc() callconv(cc) DWORD {
    return allocSlot(null);
}

pub fn TlsFree(i: DWORD) callconv(cc) BOOL {
    return freeSlot(i);
}

pub fn TlsGetValue(i: DWORD) callconv(cc) ?*anyopaque {
    if (i >= kern.tls_slots) {
        kern.setError(E.INVALID_PARAMETER);
        return null;
    }
    const t = kern.self();
    t.last_error = 0; // Windows clears it, so 0 can be told from an error
    return @ptrFromInt(t.tls[i]);
}

pub fn TlsSetValue(i: DWORD, v: ?*anyopaque) callconv(cc) BOOL {
    if (i >= kern.tls_slots) return kern.failWith(E.INVALID_PARAMETER);
    kern.self().tls[i] = @intFromPtr(v);
    return 1;
}

pub fn FlsAlloc(cb: ?k.FLS_CALLBACK) callconv(cc) DWORD {
    return allocSlot(cb);
}

pub fn FlsFree(i: DWORD) callconv(cc) BOOL {
    return freeSlot(i);
}

pub fn FlsGetValue(i: DWORD) callconv(cc) ?*anyopaque {
    if (i >= kern.tls_slots) {
        kern.setError(E.INVALID_PARAMETER);
        return null;
    }
    return @ptrFromInt(kern.self().tls[i]);
}

pub fn FlsSetValue(i: DWORD, v: ?*anyopaque) callconv(cc) BOOL {
    return TlsSetValue(i, v);
}

// A thread ends: its FLS values' callbacks
pub fn ended(t: *kern.Thread) void {
    for (&t.tls, 0..) |*v, i| {
        if (v.* == 0) continue;
        const cb = callbacks[i] orelse continue;
        const val = v.*;
        v.* = 0;
        cb(@ptrFromInt(val));
    }
}

// Every core's writes seen by the others: a full fence (one
// address space, no other processes to flush)
pub fn FlushProcessWriteBuffers() callconv(cc) void {
    // a seq_cst read-modify-write is a full barrier on every CPU:
    _ = @atomicRmw(u32, &fence_word, .Add, 0, .seq_cst);
}

var fence_word: u32 = 0;

// The stack left after an overflow: ZDOS stops a program whose stack
// runs out, so only the size is kept and told back
var stack_guarantee: u32 = 0;

pub fn SetThreadStackGuarantee(size: ?*u32) callconv(cc) BOOL {
    const s = size orelse return kern.failWith(E.INVALID_PARAMETER);
    const was = stack_guarantee;
    if (s.* > stack_guarantee) stack_guarantee = s.*;
    s.* = was;
    return 1;
}

// The core the thread runs on: ZDOS doesn't say (a task moves
// between cores), its affinity's lowest core then
pub fn GetCurrentProcessorNumber() callconv(cc) DWORD {
    const mask = kern.api().cores.affinity(me());
    if (mask == 0 or mask == std.math.maxInt(u64)) return 0;
    return @ctz(mask);
}

// THE CALLERS: frame pointers followed up from here, as far as they
// stay on the stack, upward and aligned; back: their return
// addresses, the first skip left out
pub fn RtlCaptureStackBackTrace(skip: DWORD, count: DWORD, back: ?[*]?*anyopaque, hash: ?*DWORD) callconv(cc) u16 {
    const out = back orelse return 0;
    var fp: usize = @frameAddress();
    const top = fp + 1024 * 1024;
    var n: u32 = 0;
    var seen: u32 = 0;
    var sum: u32 = 0;
    while (n < count and seen < 128) : (seen += 1) {
        if (fp == 0 or fp % @sizeOf(usize) != 0 or fp >= top) break;
        const frame: [*]const usize = @ptrFromInt(fp);
        const ret = frame[1];
        if (ret == 0) break;
        // this function's own caller is frame 0:
        if (seen >= skip) {
            out[n] = @ptrFromInt(ret);
            sum +%= @truncate(ret);
            n += 1;
        }
        const next = frame[0];
        if (next <= fp) break;
        fp = next;
    }
    if (hash) |h| h.* = sum;
    return @intCast(n);
}

// NTDLL'S PROCESS INFORMATION: the classes programs ask about

const STATUS_INFO_LENGTH_MISMATCH: u32 = 0xC0000004;
const STATUS_INVALID_INFO_CLASS: u32 = 0xC0000003;

const BasicInfo = extern struct {
    exit_status: i32,
    peb: usize,
    affinity: usize,
    base_priority: i32,
    pid: usize,
    parent: usize,
};

pub fn NtQueryInformationProcess(h: HANDLE, class: u32, out: ?*anyopaque, len: u32, got: ?*u32) callconv(cc) u32 {
    const size: u32 = switch (class) {
        0 => @sizeOf(BasicInfo),
        7, 26 => @sizeOf(usize), // ProcessDebugPort, ProcessWow64Information
        else => return STATUS_INVALID_INFO_CLASS,
    };
    if (got) |g| g.* = size;
    if (len < size or out == null) return STATUS_INFO_LENGTH_MISMATCH;
    if (class != 0) {
        @as(*align(1) usize, @ptrCast(out.?)).* = 0;
        return 0;
    }
    const own = h == kern.current_process or GetProcessId(h) == GetCurrentProcessId();
    const info: BasicInfo = .{
        .exit_status = 0x103, // STILL_ACTIVE
        .peb = if (own) teb.pebAddress() else 0,
        .affinity = 1,
        .base_priority = 8,
        .pid = if (own) GetCurrentProcessId() else GetProcessId(h),
        .parent = if (own) kern.api().tasks.parent() else 0,
    };
    @as(*align(1) BasicInfo, @ptrCast(out.?)).* = info;
    return 0;
}

// DESCRIPTIONS: a thread's name (SetThreadDescription), by its id
const Description = struct { id: u32, name: []u16 };
var descriptions: std.ArrayListUnmanaged(Description) = .empty;
var descriptions_lock: std.atomic.Value(u32) = .init(0);

fn lockDescriptions() void {
    while (descriptions_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
}

fn unlockDescriptions() void {
    descriptions_lock.store(0, .release);
}

pub fn SetThreadDescription(h: HANDLE, name: ?[*:0]const u16) callconv(cc) i32 {
    const id = GetThreadId(h);
    if (id == 0) return @bitCast(@as(u32, 0x80070006)); // E_HANDLE
    const n = name orelse return @bitCast(@as(u32, 0x80070057));
    const copy = a.dupe(u16, std.mem.span(n)) catch return @bitCast(@as(u32, 0x8007000E));
    lockDescriptions();
    defer unlockDescriptions();
    for (descriptions.items) |*d| if (d.id == id) {
        a.free(d.name);
        d.name = copy;
        return 0;
    };
    descriptions.append(a, .{ .id = id, .name = copy }) catch {
        a.free(copy);
        return @bitCast(@as(u32, 0x8007000E));
    };
    return 0;
}

// The name in a LocalAlloc block ("" if none)
pub fn GetThreadDescription(h: HANDLE, out: ?*?[*:0]u16) callconv(cc) i32 {
    const o = out orelse return @bitCast(@as(u32, 0x80070057));
    o.* = null;
    const id = GetThreadId(h);
    if (id == 0) return @bitCast(@as(u32, 0x80070006));
    lockDescriptions();
    defer unlockDescriptions();
    const name: []const u16 = for (descriptions.items) |d| {
        if (d.id == id) break d.name;
    } else &.{};
    const m = @import("memory.zig").LocalAlloc(0, (name.len + 1) * 2);
    if (m == 0) return @bitCast(@as(u32, 0x8007000E));
    const p: [*]u16 = @ptrFromInt(m);
    @memcpy(p[0..name.len], name);
    p[name.len] = 0;
    o.* = @ptrCast(p);
    return 0;
}
