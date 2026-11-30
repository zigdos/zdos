// SERVICES.CFG: each NAME=true starts NAME at startup as a
// background task, as root, apart from any session, its
// output dropped.
// NAME=true fifo 28 (or rr; priority 0-31): its scheduling.
// NAME=true -c ARGS: its command line, ARGS as written.
// Later the services group (api.zig) lists them and starts
// and stops them for admins, the same way.
const std = @import("std");
const platform = @import("../platform.zig");
const abi = @import("abi.zig");
const con = @import("console.zig");
const fs = @import("fs.zig");
const perm = @import("perm.zig");
const tasks = @import("tasks.zig");

pub const path = "\\CONF\\SERVICES.CFG";

const Error = fs.Error;

// A line: its program, started at boot or not, its scheduling
const Line = struct {
    name: []const u8,
    enabled: bool,
    policy: ?tasks.Policy = null,
    priority: ?u8 = null,
    args: []const u8 = "",
};

// The file's text (read again each time: Settings edits it)
var text_buf: [4096]u8 = undefined;

fn read(warn: bool) []const u8 {
    const d = fs.bootDrive() orelse return "";
    const f = fs.openFile(d, path, .read) catch |err| {
        if (warn and err != error.NotFound) con.printf("Cannot read {s}: {s}\n", .{ path, fs.message(err) });
        return "";
    };
    defer fs.close(f);
    var len: usize = 0;
    while (len < text_buf.len) {
        const n = platform.storage.read(f, text_buf[len..]) catch break;
        if (n == 0) break;
        len += n;
    }
    return text_buf[0..len];
}

// A NAME=value line, else null; warn: its bad words said (boot)
fn parse(raw: []const u8, warn: bool) ?Line {
    const line = std.mem.trim(u8, raw, " \t");
    if (line.len == 0 or line[0] == '#' or line[0] == ';' or line[0] == '[') return null;
    const eq = std.mem.indexOfScalar(u8, line, '=') orelse return null;
    const name = std.mem.trim(u8, line[0..eq], " \t");
    if (name.len == 0) return null;
    var value = std.mem.trim(u8, line[eq + 1 ..], " \t");
    // the first "-c" alone: the command line after it:
    var args: []const u8 = "";
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, value, at, "-c")) |k| : (at = k + 2) {
        const alone = (k == 0 or value[k - 1] == ' ' or value[k - 1] == '\t') and
            (k + 2 == value.len or value[k + 2] == ' ' or value[k + 2] == '\t');
        if (!alone) continue;
        args = std.mem.trim(u8, value[k + 2 ..], " \t");
        value = value[0..k];
        break;
    }
    var words = std.mem.tokenizeAny(u8, value, " \t,");
    var l: Line = .{ .name = name, .enabled = std.ascii.eqlIgnoreCase(words.next() orelse "", "true"), .args = args };
    while (words.next()) |w| {
        if (std.ascii.eqlIgnoreCase(w, "fifo")) l.policy = .fifo else if (std.ascii.eqlIgnoreCase(w, "rr")) l.policy = .rr else if (std.fmt.parseInt(u8, w, 10) catch null) |n| {
            if (n < tasks.priorities) l.priority = n else if (warn) con.printf("Services: {s}: priority {d} (0-31)\n", .{ name, n });
        } else if (warn) con.printf("Services: {s}: \"{s}\"? (fifo, rr, a priority)\n", .{ name, w });
    }
    return l;
}

// The tasks started, by service: the running one's id (0 none)
const max_started = 16;
var started: [max_started]struct { name: [32]u8 = undefined, len: usize = 0, id: u32 = 0 } = @splat(.{});

fn slotOf(name: []const u8) ?usize {
    for (started, 0..) |s, i| {
        if (s.id != 0 and std.ascii.eqlIgnoreCase(s.name[0..s.len], name)) return i;
    }
    return null;
}

// Its task, while it runs
fn taskOf(name: []const u8) ?u32 {
    const i = slotOf(name) orelse return null;
    const t = tasks.byId(started[i].id) orelse {
        started[i].id = 0;
        return null;
    };
    if (t.state == .zombie) {
        started[i].id = 0;
        return null;
    }
    return started[i].id;
}

fn remember(name: []const u8, id: u32) void {
    const i = slotOf(name) orelse for (started, 0..) |s, k| {
        if (s.id == 0 or tasks.byId(s.id) == null) break k;
    } else return;
    const n = @min(name.len, started[i].name.len);
    @memcpy(started[i].name[0..n], name[0..n]);
    started[i].len = n;
    started[i].id = id;
}

fn spawn(l: Line) tasks.SpawnError!u32 {
    const id = try tasks.spawn(l.name, l.args, .{ .input = .nul, .output = .nul, .errout = .nul, .policy = l.policy, .priority = l.priority, .service = true });
    remember(l.name, id);
    return id;
}

fn spawnMessage(err: tasks.SpawnError) []const u8 {
    return switch (err) {
        error.NotFound => "not found",
        error.NotProgram => "not a program",
        error.OutOfMemory => "not enough memory",
        error.TooMany => "too many tasks",
        error.NotSupported => "no tasks on this edition",
        error.InvalidArgument => "bad variables",
    };
}

// At startup: those enabled
pub fn start() void {
    var lines = std.mem.tokenizeAny(u8, read(true), "\r\n");
    while (lines.next()) |raw| {
        const l = parse(raw, true) orelse continue;
        if (!l.enabled) continue;
        if (!tasks.active()) {
            con.printf("Services: {s} needs tasks (not on this edition)\n", .{l.name});
            continue;
        }
        const id = spawn(l) catch |err| {
            con.printf("Services: {s}: {s}\n", .{ l.name, spawnMessage(err) });
            continue;
        };
        con.printf("Services: {s} started (task {d})\n", .{ l.name, id });
    }
}

// THE SERVICES GROUP

// The index-th line's service; false past the last
pub fn info(index: u32, out: *abi.ServiceInfo) bool {
    var lines = std.mem.tokenizeAny(u8, read(false), "\r\n");
    var i: u32 = 0;
    while (lines.next()) |raw| {
        const l = parse(raw, false) orelse continue;
        if (i == index) {
            out.* = .{ .enabled = @intFromBool(l.enabled), .task = taskOf(l.name) orelse 0 };
            const n = @min(l.name.len, out.name.len);
            @memcpy(out.name[0..n], l.name[0..n]);
            out.name_len = @intCast(n);
            return true;
        }
        i += 1;
    }
    return false;
}

fn lineOf(name: []const u8) ?Line {
    var lines = std.mem.tokenizeAny(u8, read(false), "\r\n");
    while (lines.next()) |raw| {
        const l = parse(raw, false) orelse continue;
        if (std.ascii.eqlIgnoreCase(l.name, name)) return l;
    }
    return null;
}

pub fn startNamed(name: []const u8) Error!void {
    try perm.mustBeAdmin();
    const l = lineOf(name) orelse return error.NotFound;
    if (taskOf(l.name) != null) return;
    _ = spawn(l) catch |err| return switch (err) {
        error.NotFound, error.NotProgram => error.NotFound,
        error.OutOfMemory, error.TooMany => error.OutOfMemory,
        error.NotSupported => error.NotSupported,
        error.InvalidArgument => error.InvalidArgument,
    };
}

pub fn stopNamed(name: []const u8) Error!void {
    try perm.mustBeAdmin();
    const id = taskOf(name) orelse return;
    tasks.signalService(id, abi.Signal.term) catch return error.AccessDenied;
}
