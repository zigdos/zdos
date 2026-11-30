// The connection's thread: the window's jobs in a queue, results
// back to it (woken by poke) and questions asked there, waited for.
// Short jobs also run between a transfer's pieces.
const std = @import("std");
const app = @import("../sftp.zig");
const zdos = @import("../zdos/zdos.zig");
const sys = @import("../zdos/system.zig");
const session = @import("session.zig");
const proto = @import("proto.zig");
const servers = @import("servers.zig");

const a = zdos.allocator;
const Attrs = proto.Attrs;

pub const Entry = struct {
    name: [256]u8 = undefined,
    len: usize = 0,
    is_dir: bool = false,
    is_link: bool = false,
    size: u64 = 0,
    mtime: u32 = 0,
    mode: ?u32 = null,
    selected: bool = false,

    pub fn text(e: *const Entry) []const u8 {
        return e.name[0..e.len];
    }
};

pub const Kind = enum { connect, disconnect, list, mkdir, rename, move, delete, props, download, upload, quit };

// A transfer's: progress shown, one at a time
pub fn long(k: Kind) bool {
    return k == .delete or k == .download or k == .upload;
}

// What a download is for: a folder chosen, a drag's files, a file
// opened
pub const Purpose = enum { save, drag, open };

pub const Job = struct {
    kind: Kind,
    server: servers.Server = .{},
    path: []u8 = &.{}, // the remote folder (list, mkdir, upload's, move's), or the local one (download's)
    to: []u8 = &.{}, // rename's new path
    items: [][]u8 = &.{}, // remote paths, or local ones (upload)
    purpose: Purpose = .save,
    seq: u32 = 0, // the window's, given back
};

pub const State = enum { idle, connecting, connected, failed };

pub const Result = struct {
    kind: enum { state, listing, done, notice, question, props },
    job: Kind = .list,
    state: State = .idle,
    seq: u32 = 0,
    path: []u8 = &.{}, // the listing's, or a download's to open
    entries: []Entry = &.{},
    text: []u8 = &.{}, // the state's, a notice, failures ("name: why" lines), properties ("label\tvalue" lines)
    failed: usize = 0,
    stopped: bool = false, // cancelled
    purpose: Purpose = .save,

    pub fn deinit(r: *Result) void {
        if (r.path.len > 0) a.free(r.path);
        if (r.entries.len > 0) a.free(r.entries);
        if (r.text.len > 0) a.free(r.text);
    }
};

pub const Progress = struct {
    kind: Kind = .download,
    done: u64 = 0,
    total: u64 = 0,
    index: usize = 0,
    count: usize = 0,
    name: [128]u8 = undefined,
    name_len: usize = 0,

    pub fn label(p: *const Progress) []const u8 {
        return p.name[0..p.name_len];
    }
};

// QUESTIONS: one at a time, the worker waiting for its answer
pub const Choice = enum { replace, keep, skip, cancel };

pub const Question = struct {
    kind: enum { secret, yes, overwrite } = .yes,
    title: [64]u8 = undefined,
    title_len: usize = 0,
    text: [600]u8 = undefined,
    text_len: usize = 0,
    ok_label: [24]u8 = undefined,
    ok_len: usize = 0,
    echo: bool = false,
    // the answer:
    ok: bool = false,
    reply: [256]u8 = undefined,
    reply_len: usize = 0,
    choice: Choice = .cancel,
    all: bool = false, // the choice for the rest too

    pub fn titleText(q: *const Question) []const u8 {
        return q.title[0..q.title_len];
    }

    pub fn body(q: *const Question) []const u8 {
        return q.text[0..q.text_len];
    }

    pub fn okText(q: *const Question) []const u8 {
        return q.ok_label[0..q.ok_len];
    }
};

var mutex: sys.Mutex = undefined;
var wake: sys.Semaphore = undefined; // a job queued
var answered: sys.Semaphore = undefined;
var jobs: std.ArrayListUnmanaged(*Job) = .empty;
var results: std.ArrayListUnmanaged(Result) = .empty;
var progress_now: Progress = .{};
var running_long = std.atomic.Value(bool).init(false);
var cancel_flag = std.atomic.Value(bool).init(false);
var quitting = std.atomic.Value(bool).init(false);
var ended = std.atomic.Value(u32).init(0);
pub var question: Question = .{};
var thread: ?u32 = null;

// THE WINDOW'S SIDE

pub fn start() bool {
    mutex = sys.Mutex.create() catch return false;
    wake = sys.Semaphore.create(0) catch return false;
    answered = sys.Semaphore.create(0) catch return false;
    // its stack: the key files' and KNOWN_HOSTS' buffers are big:
    thread = sys.threadCreate(&run, null, 1024 * 1024, null) catch return false;
    return true;
}

// The thread told to end; waited for a while (a server not
// answering keeps it)
pub fn stop() void {
    if (thread == null) return;
    quitting.store(true, .release);
    cancel_flag.store(true, .release);
    answered.post() catch {};
    queue(.{ .kind = .quit });
    const until = zdos.millis() + 3000;
    while (ended.load(.acquire) == 0 and zdos.millis() < until) zdos.sleep(20);
}

pub fn queue(j: Job) void {
    const p = a.create(Job) catch return;
    p.* = j;
    mutex.lock() catch {};
    jobs.append(a, p) catch {
        mutex.unlock() catch {};
        freeJob(p);
        return;
    };
    mutex.unlock() catch {};
    wake.post() catch {};
}

pub fn busy() bool {
    return running_long.load(.acquire);
}

pub fn cancel() void {
    cancel_flag.store(true, .release);
}

pub fn progress() Progress {
    mutex.lock() catch {};
    defer mutex.unlock() catch {};
    return progress_now;
}

// The next result (deinit it after)
pub fn take() ?Result {
    mutex.lock() catch {};
    defer mutex.unlock() catch {};
    if (results.items.len == 0) return null;
    return results.orderedRemove(0);
}

pub fn answer(ok: bool, reply: []const u8, choice: Choice, all: bool) void {
    question.ok = ok;
    question.reply_len = @min(reply.len, question.reply.len);
    @memcpy(question.reply[0..question.reply_len], reply[0..question.reply_len]);
    question.choice = choice;
    question.all = all;
    answered.post() catch {};
}

pub fn dupe(s: []const u8) []u8 {
    return a.dupe(u8, s) catch &.{};
}

pub fn dupeList(paths: []const []const u8) [][]u8 {
    var out = a.alloc([]u8, paths.len) catch return &.{};
    for (paths, 0..) |p, i| out[i] = dupe(p);
    return out;
}

fn freeJob(j: *Job) void {
    if (j.path.len > 0) a.free(j.path);
    if (j.to.len > 0) a.free(j.to);
    for (j.items) |p| if (p.len > 0) a.free(p);
    if (j.items.len > 0) a.free(j.items);
    a.destroy(j);
}

// THE THREAD'S SIDE

fn post(r: Result) void {
    mutex.lock() catch {};
    results.append(a, r) catch {
        var x = r;
        x.deinit();
    };
    mutex.unlock() catch {};
    app.client.poke();
}

pub fn notice(comptime fmt: []const u8, args: anytype) void {
    var b: [600]u8 = undefined;
    post(.{ .kind = .notice, .text = dupe(std.fmt.bufPrint(&b, fmt, args) catch return) });
}

pub fn banner(text: []const u8) void {
    const t = std.mem.trim(u8, text, " \r\n");
    if (t.len > 0) post(.{ .kind = .notice, .text = dupe(t) });
}

fn setText(buf: []u8, len: *usize, v: []const u8) void {
    len.* = @min(v.len, buf.len);
    @memcpy(buf[0..len.*], v[0..len.*]);
}

pub fn askSecret(title: []const u8, prompt: []const u8, echo: bool, out: []u8) ?[]const u8 {
    var q: Question = .{ .kind = .secret, .echo = echo };
    setText(&q.title, &q.title_len, title);
    setText(&q.text, &q.text_len, prompt);
    setText(&q.ok_label, &q.ok_len, "OK");
    if (!askWait(q)) return null;
    const n = @min(question.reply_len, out.len);
    @memcpy(out[0..n], question.reply[0..n]);
    std.crypto.secureZero(u8, &question.reply);
    return out[0..n];
}

pub fn askYes(title: []const u8, text: []const u8, ok_label: []const u8) bool {
    var q: Question = .{ .kind = .yes };
    setText(&q.title, &q.title_len, title);
    setText(&q.text, &q.text_len, text);
    setText(&q.ok_label, &q.ok_len, ok_label);
    return askWait(q);
}

// The question posted, the answer waited for
fn askWait(q: Question) bool {
    if (quitting.load(.acquire)) return false;
    question = q;
    question.ok = false;
    question.reply_len = 0;
    question.choice = .cancel;
    post(.{ .kind = .question });
    while (true) {
        answered.wait(500) catch {
            if (quitting.load(.acquire)) return false;
            continue;
        };
        break;
    }
    if (quitting.load(.acquire)) return false;
    return question.ok;
}

fn askOverwrite(name: []const u8, remote: bool) Choice {
    var q: Question = .{ .kind = .overwrite };
    setText(&q.title, &q.title_len, "Replace or keep both");
    var tb: [600]u8 = undefined;
    setText(&q.text, &q.text_len, std.fmt.bufPrint(&tb, "{s} is already {s}.", .{ name, if (remote) "on the server" else "in the folder" }) catch name);
    setText(&q.ok_label, &q.ok_len, "Replace");
    if (!askWait(q) and question.choice == .cancel) return .cancel;
    return question.choice;
}

fn cancelled() bool {
    return cancel_flag.load(.acquire);
}

var sess: ?*session.Session = null;
var sftp: proto.Sftp = undefined;

fn run(_: ?*anyopaque) callconv(zdos.cc) usize {
    _ = zdos.tlsStart();
    while (!quitting.load(.acquire)) {
        wake.wait(null) catch continue;
        const j = next(false) orelse continue;
        defer freeJob(j);
        if (j.kind == .quit) break;
        doJob(j);
    }
    if (sess) |s| {
        s.close();
        s.deinit();
        sess = null;
    }
    ended.store(1, .release);
    return 0;
}

// The first job queued (short: a short one only)
fn next(short: bool) ?*Job {
    mutex.lock() catch {};
    defer mutex.unlock() catch {};
    for (jobs.items, 0..) |j, i| {
        if (short and (long(j.kind) or j.kind == .connect or j.kind == .disconnect or j.kind == .quit)) continue;
        return jobs.orderedRemove(i);
    }
    return null;
}

// Short jobs waiting, done now (between a transfer's pieces)
fn serviceShort() void {
    while (next(true)) |j| {
        defer freeJob(j);
        // the semaphore's count for it:
        wake.wait(0) catch {};
        doJob(j);
    }
}

fn shortWaiting() bool {
    mutex.lock() catch {};
    defer mutex.unlock() catch {};
    for (jobs.items) |j| {
        if (!long(j.kind) and j.kind != .connect and j.kind != .disconnect and j.kind != .quit) return true;
    }
    return false;
}

fn doJob(j: *Job) void {
    switch (j.kind) {
        .connect => connect(j),
        .disconnect => {
            drop("");
            post(.{ .kind = .state, .state = .idle });
        },
        .quit => {},
        else => {
            if (sess == null) {
                post(.{ .kind = .done, .job = j.kind, .seq = j.seq, .failed = 1, .text = dupe("Not connected") });
                return;
            }
            if (long(j.kind)) {
                cancel_flag.store(false, .release);
                mutex.lock() catch {};
                progress_now = .{ .kind = j.kind };
                mutex.unlock() catch {};
                running_long.store(true, .release);
            }
            defer if (long(j.kind)) running_long.store(false, .release);
            switch (j.kind) {
                .list => listJob(j),
                .mkdir => simple(j),
                .rename => simple(j),
                .move => move(j),
                .props => props(j),
                .delete => delete(j),
                .download => download(j),
                .upload => upload(j),
                else => {},
            }
        },
    }
}

// The connection gone (its error's words told)
fn drop(text: []const u8) void {
    const s = sess orelse return;
    s.close();
    s.deinit();
    sess = null;
    if (text.len > 0) post(.{ .kind = .state, .state = .failed, .text = dupe(text) });
}

// An error of the server's, the connection still good (false);
// else the connection's, which is dropped (true)
fn fatal(err: anyerror) bool {
    switch (err) {
        error.NoSuchFile, error.PermissionDenied, error.Failure, error.BadMessage, error.Unsupported, error.Eof, error.BadReply => return false,
        else => {},
    }
    var b: [200]u8 = undefined;
    drop(std.fmt.bufPrint(&b, "Connection lost: {s}", .{proto.errorText(err)}) catch "Connection lost");
    return true;
}

fn why(err: anyerror) []const u8 {
    if (err == error.Failure and sftp.message_len > 0) return sftp.serverMessage();
    return proto.errorText(err);
}

// CONNECTING

fn connect(j: *Job) void {
    drop("");
    cancel_flag.store(false, .release);
    post(.{ .kind = .state, .state = .connecting });
    const sv = &j.server;
    var user_buf: [64]u8 = undefined;
    const user = if (sv.user.len > 0) sv.user.get() else zdos.getVar("USER", &user_buf) orelse "root";
    session.why_len = 0;
    const s = session.open(.{ .host = sv.host.get(), .port = sv.port, .user = user, .key = sv.key.get() }) catch |err| {
        // a new host key turned down: nothing more to say:
        const text = if (session.why_len > 0) session.why[0..session.why_len] else if (err == error.HostKeyRejected) "Cancelled" else session.errorText(err);
        post(.{ .kind = .state, .state = .failed, .text = dupe(text) });
        return;
    };
    sess = s;
    sftp = .{ .s = s };
    sftp.start() catch |err| {
        drop("");
        post(.{ .kind = .state, .state = .failed, .text = dupe(proto.errorText(err)) });
        return;
    };
    // the folder to begin in, else the home:
    var pb: [1024]u8 = undefined;
    const first = if (sv.dir.len > 0) sv.dir.get() else ".";
    const home = sftp.realpath(first, &pb) catch sftp.realpath(".", &pb) catch "/";
    post(.{ .kind = .state, .state = .connected, .text = dupe(home) });
}

// LISTING

const Lister = struct {
    list: std.ArrayListUnmanaged(Entry) = .empty,

    fn each(l: *Lister, name: []const u8, x: Attrs) void {
        if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return;
        var e: Entry = .{ .is_dir = x.isDir(), .is_link = x.isLink(), .size = x.size orelse 0, .mtime = x.mtime orelse 0, .mode = x.mode };
        e.len = @min(name.len, e.name.len);
        @memcpy(e.name[0..e.len], name[0..e.len]);
        l.list.append(a, e) catch {};
    }
};

// A folder's entries (links as what they point to, marked)
fn readFolder(path: []const u8, out: *std.ArrayListUnmanaged(Entry)) proto.Error!void {
    const h = try sftp.openDir(path);
    var l: Lister = .{ .list = out.* };
    defer out.* = l.list;
    while (true) {
        const more = sftp.readDir(&h, &l, Lister.each) catch |err| {
            sftp.closeHandle(&h) catch {};
            return err;
        };
        if (!more) break;
    }
    try sftp.closeHandle(&h);
    for (l.list.items) |*e| {
        if (!e.is_link) continue;
        var pb: [1024]u8 = undefined;
        const x = sftp.stat(app.remoteJoin(&pb, path, e.text())) catch |err| {
            if (fatal(err)) return err;
            continue;
        };
        e.is_dir = x.isDir();
        e.size = x.size orelse e.size;
    }
}

// A path typed (relative, with "..") made the server's own first
fn listJob(j: *Job) void {
    var entries: std.ArrayListUnmanaged(Entry) = .empty;
    var pb: [1024]u8 = undefined;
    const plain = j.path.len > 0 and j.path[0] == '/' and std.mem.indexOf(u8, j.path, "/.") == null and std.mem.indexOf(u8, j.path, "//") == null;
    const path = if (plain) j.path else sftp.realpath(j.path, &pb) catch |err| return listFailed(j, err);
    readFolder(path, &entries) catch |err| {
        entries.deinit(a);
        return listFailed(j, err);
    };
    post(.{ .kind = .listing, .seq = j.seq, .path = dupe(path), .entries = entries.toOwnedSlice(a) catch &.{} });
}

fn listFailed(j: *Job, err: anyerror) void {
    const lost = fatal(err);
    post(.{ .kind = .listing, .seq = j.seq, .path = dupe(j.path), .failed = 1, .text = if (lost) &.{} else dupe(why(err)) });
}

// mkdir (path) and rename (path to to)
fn simple(j: *Job) void {
    const r = if (j.kind == .mkdir) sftp.mkdir(j.path) else sftp.rename(j.path, j.to);
    r catch |err| {
        if (fatal(err)) return;
        return post(.{ .kind = .done, .job = j.kind, .seq = j.seq, .failed = 1, .text = dupe(why(err)) });
    };
    post(.{ .kind = .done, .job = j.kind, .seq = j.seq });
}

// The items into the folder path (renamed there)
fn move(j: *Job) void {
    var fails: Fails = .{};
    for (j.items) |from| {
        var pb: [1024]u8 = undefined;
        const to = app.remoteJoin(&pb, j.path, app.remoteBase(from));
        if (std.mem.eql(u8, to, from)) continue;
        sftp.rename(from, to) catch |err| {
            if (fatal(err)) return fails.deinit();
            fails.add(app.remoteBase(from), why(err));
        };
    }
    post(fails.result(.move, j.seq));
}

// What failed: "name: why" lines
const Fails = struct {
    text: std.ArrayListUnmanaged(u8) = .empty,
    count: usize = 0,

    fn add(f: *Fails, name: []const u8, reason: []const u8) void {
        f.count += 1;
        f.text.writer(a).print("{s}: {s}\n", .{ name, reason }) catch {};
    }

    fn deinit(f: *Fails) void {
        f.text.deinit(a);
    }

    fn result(f: *Fails, k: Kind, seq: u32) Result {
        return .{ .kind = .done, .job = k, .seq = seq, .failed = f.count, .text = f.text.toOwnedSlice(a) catch &.{} };
    }
};

// PROPERTIES: "label\tvalue" lines

const Count = struct { bytes: u64 = 0, files: u64 = 0, folders: u64 = 0, cut: bool = false };

fn countTree(path: []const u8, c: *Count, depth: u32) proto.Error!void {
    if (depth > 24 or c.files + c.folders > 20000) {
        c.cut = true;
        return;
    }
    var entries: std.ArrayListUnmanaged(Entry) = .empty;
    defer entries.deinit(a);
    var h = try sftp.openDir(path);
    var l: Lister = .{ .list = entries };
    while (sftp.readDir(&h, &l, Lister.each) catch |err| {
        sftp.closeHandle(&h) catch {};
        entries = l.list;
        return err;
    }) {}
    entries = l.list;
    try sftp.closeHandle(&h);
    for (entries.items) |*e| {
        if (e.is_dir) {
            c.folders += 1;
            var pb: [1024]u8 = undefined;
            const sub = app.remoteJoin(&pb, path, e.text());
            var copy: [1024]u8 = undefined;
            @memcpy(copy[0..sub.len], sub);
            countTree(copy[0..sub.len], c, depth + 1) catch |err| if (fatal(err)) return err;
        } else {
            c.files += 1;
            c.bytes += e.size;
        }
    }
}

fn props(j: *Job) void {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    const w = out.writer(a);
    var sb: [64]u8 = undefined;
    if (j.items.len > 1) {
        var c: Count = .{};
        for (j.items) |p| {
            const x = sftp.lstat(p) catch |err| {
                if (fatal(err)) return out.deinit(a);
                continue;
            };
            if (x.isDir()) {
                c.folders += 1;
                countTree(p, &c, 1) catch |err| if (fatal(err)) return out.deinit(a);
            } else {
                c.files += 1;
                c.bytes += x.size orelse 0;
            }
        }
        w.print("Items\t{d} selected\nLocation\t{s}\nSize\t{s}{s}\nContains\t{d} files, {d} folders\n", .{ j.items.len, app.remoteDir(j.items[0]), app.sizeText(&sb, c.bytes), if (c.cut) " or more" else "", c.files, c.folders }) catch {};
        return post(.{ .kind = .props, .text = out.toOwnedSlice(a) catch &.{} });
    }
    const p = j.items[0];
    const lx = sftp.lstat(p) catch |err| {
        out.deinit(a);
        if (fatal(err)) return;
        return post(.{ .kind = .done, .job = .props, .failed = 1, .text = dupe(why(err)) });
    };
    const x = if (lx.isLink()) sftp.stat(p) catch lx else lx;
    const name = app.remoteBase(p);
    w.print("Name\t{s}\n", .{if (name.len > 0) name else p}) catch {};
    const kind: []const u8 = if (x.isDir()) (if (lx.isLink()) "Link to a folder" else "Folder") else if (lx.isLink()) "Link" else app.typeText(&sb, name);
    w.print("Type\t{s}\nLocation\t{s}\n", .{ kind, app.remoteDir(p) }) catch {};
    if (x.isDir()) {
        var c: Count = .{};
        countTree(p, &c, 1) catch |err| if (fatal(err)) return out.deinit(a);
        w.print("Size\t{s}{s}\nContains\t{d} files, {d} folders\n", .{ app.sizeText(&sb, c.bytes), if (c.cut) " or more" else "", c.files, c.folders }) catch {};
    } else w.print("Size\t{s}\n", .{app.sizeText(&sb, x.size orelse 0)}) catch {};
    var tb: [32]u8 = undefined;
    if (x.mtime) |t| w.print("Modified\t{s}\n", .{app.timeText(&tb, t)}) catch {};
    if (x.atime) |t| w.print("Accessed\t{s}\n", .{app.timeText(&tb, t)}) catch {};
    if (x.mode) |m| {
        var mb: [16]u8 = undefined;
        w.print("Permissions\t{s} ({o:0>3})\n", .{ app.modeText(&mb, m, x.isDir()), m & 0o7777 }) catch {};
    }
    if (x.uid) |u| w.print("Owner\tuser {d}, group {d}\n", .{ u, x.gid orelse 0 }) catch {};
    post(.{ .kind = .props, .text = out.toOwnedSlice(a) catch &.{} });
}

// TRANSFERS: a plan of steps (folders before their contents) done
// in order, a file's failure told and the rest gone on with

const Step = struct {
    from: []u8,
    to: []u8,
    is_dir: bool,
    size: u64 = 0,
    mtime: ?u32 = null,
    top: bool = false, // an item chosen, not one inside a folder
};

var plan: std.ArrayListUnmanaged(Step) = .empty;
var policy: ?Choice = null; // a choice for the rest

fn clearPlan() void {
    for (plan.items) |st| {
        a.free(st.from);
        a.free(st.to);
    }
    plan.clearRetainingCapacity();
    policy = null;
}

fn addStep(st: Step) void {
    const f = a.dupe(u8, st.from) catch return;
    const t = a.dupe(u8, st.to) catch {
        a.free(f);
        return;
    };
    var x = st;
    x.from = f;
    x.to = t;
    plan.append(a, x) catch {
        a.free(f);
        a.free(t);
    };
    mutex.lock() catch {};
    progress_now.total += st.size;
    progress_now.count = plan.items.len;
    mutex.unlock() catch {};
}

fn setProgress(index: usize, name: []const u8) void {
    mutex.lock() catch {};
    defer mutex.unlock() catch {};
    progress_now.index = index + 1;
    setText(&progress_now.name, &progress_now.name_len, name);
}

fn addDone(n: u64) void {
    mutex.lock() catch {};
    defer mutex.unlock() catch {};
    progress_now.done += n;
}

// The choice for an item there already
fn decide(name: []const u8, remote: bool) Choice {
    if (policy) |p| return p;
    const c = askOverwrite(name, remote);
    if (question.all and c != .cancel) policy = c;
    return c;
}

// DELETING: a tree's files, then its folders (links not followed)

fn planDelete(path: []const u8, depth: u32) proto.Error!void {
    const x = try sftp.lstat(path);
    if (!x.isDir() or depth > 32) return addStep(.{ .from = @constCast(path), .to = @constCast(""), .is_dir = false, .size = 1 });
    var entries: std.ArrayListUnmanaged(Entry) = .empty;
    defer entries.deinit(a);
    var h = try sftp.openDir(path);
    var l: Lister = .{ .list = entries };
    while (sftp.readDir(&h, &l, Lister.each) catch |err| {
        sftp.closeHandle(&h) catch {};
        entries = l.list;
        return err;
    }) {}
    entries = l.list;
    try sftp.closeHandle(&h);
    for (entries.items) |*e| {
        var pb: [1024]u8 = undefined;
        const sub = app.remoteJoin(&pb, path, e.text());
        var copy: [1024]u8 = undefined;
        @memcpy(copy[0..sub.len], sub);
        try planDelete(copy[0..sub.len], depth + 1);
    }
    addStep(.{ .from = @constCast(path), .to = @constCast(""), .is_dir = true, .size = 1 });
}

fn delete(j: *Job) void {
    defer clearPlan();
    var fails: Fails = .{};
    for (j.items) |p| {
        planDelete(p, 0) catch |err| {
            if (fatal(err)) return fails.deinit();
            fails.add(app.remoteBase(p), why(err));
        };
    }
    for (plan.items, 0..) |st, i| {
        if (cancelled()) break;
        setProgress(i, app.remoteBase(st.from));
        const r = if (st.is_dir) sftp.rmdir(st.from) else sftp.remove(st.from);
        r catch |err| {
            if (fatal(err)) return fails.deinit();
            fails.add(app.remoteBase(st.from), why(err));
        };
        addDone(1);
        if (i % 16 == 15) serviceShort();
        if (sess == null) return fails.deinit();
    }
    post(fails.result(.delete, j.seq));
}

// DOWNLOADING

fn planDownload(from: []const u8, to: []const u8, top: bool, depth: u32) proto.Error!void {
    const x = try sftp.stat(from);
    if (!x.isDir()) return addStep(.{ .from = @constCast(from), .to = @constCast(to), .is_dir = false, .size = x.size orelse 0, .mtime = x.mtime, .top = top });
    addStep(.{ .from = @constCast(from), .to = @constCast(to), .is_dir = true, .top = top });
    if (depth > 24) return;
    var entries: std.ArrayListUnmanaged(Entry) = .empty;
    defer entries.deinit(a);
    try readFolder(from, &entries);
    for (entries.items) |*e| {
        var fb: [1024]u8 = undefined;
        var tb: [800]u8 = undefined;
        var nb: [256]u8 = undefined;
        const f = app.remoteJoin(&fb, from, e.text());
        const t = app.join(&tb, to, app.localName(&nb, e.text()));
        var fc: [1024]u8 = undefined;
        var tc: [800]u8 = undefined;
        @memcpy(fc[0..f.len], f);
        @memcpy(tc[0..t.len], t);
        try planDownload(fc[0..f.len], tc[0..t.len], false, depth + 1);
    }
}

fn download(j: *Job) void {
    defer clearPlan();
    var fails: Fails = .{};
    // nothing asked for a drag's or an opened file's; a drag's made
    // in a folder beside, renamed when all of them are there:
    var sb: [800]u8 = undefined;
    const dir = if (j.purpose == .drag) std.fmt.bufPrint(&sb, "{s}~", .{j.path}) catch return else j.path;
    if (j.purpose != .save) app.makeDirs(dir);
    // one item's name chosen (Save as asked about replacing it):
    const named = j.to.len > 0 and j.items.len == 1;
    if (named) policy = .replace;
    for (j.items) |p| {
        var tb: [800]u8 = undefined;
        var nb: [256]u8 = undefined;
        const to = app.join(&tb, dir, if (named) j.to else app.localName(&nb, app.remoteBase(p)));
        var copy: [800]u8 = undefined;
        @memcpy(copy[0..to.len], to);
        planDownload(p, copy[0..to.len], true, 0) catch |err| {
            if (fatal(err)) return fails.deinit();
            fails.add(app.remoteBase(p), why(err));
        };
    }
    var stopped = false;
    var opened: []const u8 = "";
    var i: usize = 0;
    while (i < plan.items.len) : (i += 1) {
        const st = plan.items[i];
        if (cancelled()) {
            stopped = true;
            break;
        }
        setProgress(i, app.remoteBase(st.from));
        if (st.is_dir) {
            zdos.makeDir(st.to) catch |err| if (err != error.AlreadyExists) fails.add(app.remoteBase(st.from), zdos.message(err));
            continue;
        }
        var to: []const u8 = st.to;
        var nb: [800]u8 = undefined;
        if (j.purpose == .save) if (zdos.stat(to)) |_| {
            switch (decide(std.fs.path.basenameWindows(to), false)) {
                .replace => {},
                .keep => to = app.freeLocal(to, &nb),
                .skip => {
                    addDone(st.size);
                    continue;
                },
                .cancel => {
                    stopped = true;
                    break;
                },
            }
        } else |_| {};
        getFile(st.from, to, st.mtime) catch |err| {
            if (err == error.Cancelled) {
                stopped = true;
                break;
            }
            if (!isLocal(err) and fatal(err)) return fails.deinit();
            fails.add(app.remoteBase(st.from), if (isLocal(err)) zdos.message(@errorCast(err)) else why(err));
            continue;
        };
        if (st.top) opened = st.to;
        serviceShort();
        if (sess == null) return fails.deinit();
    }
    var r = fails.result(.download, j.seq);
    r.purpose = j.purpose;
    r.stopped = stopped;
    if (j.purpose == .drag) {
        if (stopped) zdos.deleteTree(dir) catch {} else zdos.move(dir, j.path) catch {};
    }
    if (!stopped and j.purpose == .open) r.path = dupe(opened);
    post(r);
}

fn isLocal(err: anyerror) bool {
    inline for (@typeInfo(zdos.Error).error_set.?) |e| {
        if (err == @field(anyerror, e.name)) return true;
    }
    return false;
}

const depth_ahead = 8; // requests sent before their replies
const piece: u32 = 32768;

// One remote file into the local path, read ahead; a partial one
// deleted
fn getFile(from: []const u8, to: []const u8, mtime: ?u32) anyerror!void {
    const h = try sftp.open(from, proto.Pflag.read, .{});
    // (a short job meanwhile may have lost the connection: then
    // nothing more is sent)
    var open_h = true;
    defer if (open_h and sess != null) sftp.closeHandle(&h) catch {};
    const f = try zdos.open(to, .write);
    var good = false;
    defer {
        f.close();
        if (!good) zdos.delete(to) catch {};
    }
    const Ahead = struct { id: u32, len: u32 };
    var q: [depth_ahead]Ahead = undefined;
    var qn: usize = 0; // the oldest first
    var next_off: u64 = 0;
    var at: u64 = 0;
    var eof = false;
    var failure: ?anyerror = null;
    var pieces: u32 = 0;
    while (true) {
        // a pause for short jobs (nothing on its way then):
        const pause = pieces >= 32 and shortWaiting();
        while (!eof and failure == null and !pause and !cancelled() and qn < depth_ahead) {
            q[qn] = .{ .id = try sftp.sendRead(&h, next_off, piece), .len = piece };
            qn += 1;
            next_off += piece;
        }
        if (qn == 0) {
            if (pause and failure == null and !eof and !cancelled()) {
                serviceShort();
                pieces = 0;
                if (sess == null) return error.Closed;
                continue;
            }
            break;
        }
        const rep = try sftp.next();
        const want = q[0];
        std.mem.copyForwards(Ahead, q[0 .. qn - 1], q[1..qn]);
        qn -= 1;
        if (rep.id != want.id) return error.BadReply;
        if (eof or failure != null or cancelled()) continue;
        if (rep.status) |code| {
            if (code == proto.eof_status) {
                eof = true;
            } else failure = proto.codeError(code);
            continue;
        }
        f.writeAll(rep.data) catch |err| {
            failure = err;
            continue;
        };
        at += rep.data.len;
        addDone(rep.data.len);
        pieces += 1;
        // short: the ones after it are dropped, asked again from here:
        if (rep.data.len < want.len) {
            while (qn > 0) {
                _ = try sftp.next();
                qn -= 1;
            }
            next_off = at;
        }
    }
    open_h = false;
    try sftp.closeHandle(&h);
    if (cancelled()) return error.Cancelled;
    if (failure) |err| return err;
    if (mtime) |t| f.setTime(app.fromUnix(t)) catch {};
    good = true;
}

// UPLOADING

fn planUpload(from: []const u8, to: []const u8, top: bool, depth: u32) void {
    const st = zdos.stat(from) catch return;
    if (!st.is_dir) return addStep(.{ .from = @constCast(from), .to = @constCast(to), .is_dir = false, .size = st.size, .mtime = app.unixTime(st.modified), .top = top });
    addStep(.{ .from = @constCast(from), .to = @constCast(to), .is_dir = true, .top = top });
    if (depth > 24) return;
    const d = zdos.openDir(from) catch return;
    defer d.close();
    var e: zdos.DirEntry = undefined;
    while (d.next(&e) catch false) {
        const n = e.name();
        if (std.mem.eql(u8, n, ".") or std.mem.eql(u8, n, "..")) continue;
        var fb: [800]u8 = undefined;
        var tb: [1024]u8 = undefined;
        const f = app.join(&fb, from, n);
        const t = app.remoteJoin(&tb, to, n);
        var fc: [800]u8 = undefined;
        var tc: [1024]u8 = undefined;
        @memcpy(fc[0..f.len], f);
        @memcpy(tc[0..t.len], t);
        planUpload(fc[0..f.len], tc[0..t.len], false, depth + 1);
    }
}

fn upload(j: *Job) void {
    defer clearPlan();
    var fails: Fails = .{};
    for (j.items) |p| {
        const base = std.fs.path.basenameWindows(std.mem.trimRight(u8, p, "\\"));
        if (base.len == 0 or base[base.len - 1] == ':') {
            fails.add(p, "A drive can't be sent");
            continue;
        }
        var tb: [1024]u8 = undefined;
        const to = app.remoteJoin(&tb, j.path, base);
        var copy: [1024]u8 = undefined;
        @memcpy(copy[0..to.len], to);
        planUpload(std.mem.trimRight(u8, p, "\\"), copy[0..to.len], true, 0);
    }
    var stopped = false;
    var i: usize = 0;
    while (i < plan.items.len) : (i += 1) {
        const st = plan.items[i];
        if (cancelled()) {
            stopped = true;
            break;
        }
        setProgress(i, std.fs.path.basenameWindows(st.from));
        // there already: a folder taken as it is, a file asked about:
        const there: ?Attrs = sftp.stat(st.to) catch |err| blk: {
            if (fatal(err)) return fails.deinit();
            break :blk null;
        };
        if (st.is_dir) {
            if (there) |x| if (x.isDir()) continue;
            sftp.mkdir(st.to) catch |err| {
                if (fatal(err)) return fails.deinit();
                fails.add(std.fs.path.basenameWindows(st.from), why(err));
            };
            continue;
        }
        var to: []const u8 = st.to;
        var nb: [1024]u8 = undefined;
        if (there != null) switch (decide(app.remoteBase(st.to), true)) {
            .replace => {},
            .keep => to = freeRemote(st.to, &nb) catch |err| {
                if (fatal(err)) return fails.deinit();
                fails.add(app.remoteBase(st.to), why(err));
                continue;
            },
            .skip => {
                addDone(st.size);
                continue;
            },
            .cancel => {
                stopped = true;
                break;
            },
        };
        putFile(st.from, to, st.mtime) catch |err| {
            if (err == error.Cancelled) {
                stopped = true;
                break;
            }
            if (!isLocal(err) and fatal(err)) return fails.deinit();
            fails.add(std.fs.path.basenameWindows(st.from), if (isLocal(err)) zdos.message(@errorCast(err)) else why(err));
            continue;
        };
        serviceShort();
        if (sess == null) return fails.deinit();
    }
    var r = fails.result(.upload, j.seq);
    r.stopped = stopped;
    post(r);
}

// "name - Copy.ext" ... one the folder lacks
fn freeRemote(path: []const u8, buf: []u8) proto.Error![]const u8 {
    const dir = app.remoteDir(path);
    const name = app.remoteBase(path);
    const ext = std.fs.path.extension(name);
    const stem = name[0 .. name.len - ext.len];
    var n: u32 = 1;
    while (n < 1000) : (n += 1) {
        var cb: [300]u8 = undefined;
        const cand = if (n == 1) std.fmt.bufPrint(&cb, "{s} - Copy{s}", .{ stem, ext }) catch return error.Failure else std.fmt.bufPrint(&cb, "{s} - Copy ({d}){s}", .{ stem, n, ext }) catch return error.Failure;
        const full = app.remoteJoin(buf, dir, cand);
        _ = sftp.stat(full) catch |err| {
            if (err == error.NoSuchFile) return full;
            return err;
        };
    }
    return error.Failure;
}

const send_piece = 32000; // with its header, one channel packet

// One local file to the remote path, written ahead; a partial one
// removed
fn putFile(from: []const u8, to: []const u8, mtime: ?u32) anyerror!void {
    const f = try zdos.open(from, .read);
    defer f.close();
    // the file's own mode, where its drive keeps one (not FAT):
    const mode: u32 = if (zdos.statEx(from)) |x|
        (if (x.valid & zdos.StatValid.mode != 0 and x.mode & 0o777 != 0) x.mode & 0o777 else 0o644)
    else |_| 0o644;
    const h = try sftp.open(to, proto.Pflag.write | proto.Pflag.creat | proto.Pflag.trunc, .{ .mode = mode });
    var good = false;
    defer if (!good and sess != null) {
        sftp.remove(to) catch {};
    };
    var open_h = true;
    defer if (open_h and sess != null) sftp.closeHandle(&h) catch {};
    var ids: [depth_ahead]u32 = undefined;
    var qn: usize = 0;
    var off: u64 = 0;
    var ended_local = false;
    var failure: ?anyerror = null;
    var pieces: u32 = 0;
    var buf: [send_piece]u8 = undefined;
    while (true) {
        const pause = pieces >= 32 and shortWaiting();
        while (!ended_local and failure == null and !pause and !cancelled() and qn < depth_ahead) {
            const n = f.read(&buf) catch |err| {
                failure = err;
                break;
            };
            if (n == 0) {
                ended_local = true;
                break;
            }
            ids[qn] = try sftp.sendWrite(&h, off, buf[0..n]);
            qn += 1;
            off += n;
            addDone(n);
            pieces += 1;
        }
        if (qn == 0) {
            if (pause and failure == null and !ended_local and !cancelled()) {
                serviceShort();
                pieces = 0;
                if (sess == null) return error.Closed;
                continue;
            }
            break;
        }
        const rep = try sftp.next();
        if (rep.id != ids[0]) return error.BadReply;
        std.mem.copyForwards(u32, ids[0 .. qn - 1], ids[1..qn]);
        qn -= 1;
        if (rep.status) |code| {
            if (code != proto.ok_status and failure == null) failure = proto.codeError(code);
        } else return error.BadReply;
    }
    open_h = false;
    try sftp.closeHandle(&h);
    if (cancelled()) return error.Cancelled;
    if (failure) |err| return err;
    if (mtime) |t| sftp.setstat(to, .{ .mtime = t }) catch {};
    good = true;
}
