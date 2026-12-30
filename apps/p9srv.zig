// P9SRV [-stop]: shares the folders in P9.CFG, a service
//   P9SRV -client TOKEN   (its own) a client's task
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const sys = @import("zdos/system.zig");
const net = @import("zdos/net.zig");
const users = @import("zdos/users.zig");
const service = @import("zdos/service.zig");
const session = @import("p9srv/session.zig");
const system = @import("p9srv/system.zig");
const wire = @import("p9srv/wire.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 1, 1, 0 };

const Config = struct {
    port: u16 = 5640,
    most_clients: usize = 16,
    no_key: bool = false,
    shares: [32]session.Share = undefined,
    count: usize = 0,
};

var cfg: Config = .{};
var key_buf: [40]u8 = undefined; // a new one
var key: []const u8 = "";

pub fn main(args: []const u8) u8 {
    const text = std.mem.trim(u8, args, " \t");
    if (std.mem.startsWith(u8, text, "-client ")) return client(text[8..]);
    if (std.ascii.eqlIgnoreCase(text, "-stop")) return service.command("P9SRV", text).?;
    if (text.len > 0) {
        zdos.print("P9SRV [-stop]   (a service: P9SRV=true in \\CONF\\SERVICES.CFG; docs/NETWORK.md)\n");
        return 1;
    }
    if (!users.isRoot()) {
        zdos.printError("P9SRV: starts as root\n");
        return 1;
    }
    load();
    if (cfg.count == 0) return fatal("no folder to share: READ= and WRITE= in P9.CFG", null);
    if (!cfg.no_key) {
        makeKey() catch |err| return fatal("P9.KEY", err);
        if (key.len < wire.least_key) return fatal("P9.KEY: a key has at least 8 characters", null);
    }
    const listener = listen() catch |err| return fatal("the port", err);
    service.catchSignals();
    system.log("port {d}, {d} folder{s}{s}", .{ cfg.port, cfg.count, if (cfg.count == 1) "" else "s", if (cfg.no_key) ", no key" else "" });
    zdos.printf("P9SRV: port {d}\n", .{cfg.port});
    serve(listener);
    system.log("stopped", .{});
    return 0;
}

fn fatal(what: []const u8, err: ?zdos.Error) u8 {
    const why = if (err) |e| zdos.message(e) else "";
    system.log("{s} {s}", .{ what, why });
    zdos.eprintf("P9SRV: {s} {s}\n", .{ what, why });
    return 1;
}

// SETTINGS

fn confPath(buf: *[32]u8, name: []const u8) []const u8 {
    return std.fmt.bufPrint(buf, "{c}:\\CONF\\{s}", .{ service.drive(), name }) catch unreachable;
}

fn load() void {
    var buf: [32]u8 = undefined;
    const data = service.readAll(confPath(&buf, "P9.CFG"), 64 << 10) orelse "";
    var it = service.lines(data); // kept: the names are in it
    while (it.next()) |line| switch (line) {
        .setting => |s| if (is(s.name, "PORT")) {
            cfg.port = std.fmt.parseInt(u16, s.value, 10) catch cfg.port;
        } else if (is(s.name, "MAX_CLIENTS")) {
            cfg.most_clients = std.math.clamp(std.fmt.parseInt(usize, s.value, 10) catch cfg.most_clients, 1, most_tasks);
        } else if (is(s.name, "NO_KEY")) {
            cfg.no_key = is(s.value, "true");
        } else if (is(s.name, "LOG")) {
            system.log_file.set(s.value);
        },
        .words => {},
    };
    // The folders last, as they may log:
    it = service.lines(data);
    while (it.next()) |line| switch (line) {
        .setting => |s| {
            const write = is(s.name, "WRITE");
            if (!write and !is(s.name, "READ")) continue;
            var list = std.mem.tokenizeScalar(u8, s.value, ',');
            while (list.next()) |x| share(x, write);
        },
        .words => {},
    };
    if (service.readAll(confPath(&buf, "P9.KEY"), 16 << 10)) |text| key = wire.keyFor(text, "");
}

// NAME=FOLDER
fn share(text: []const u8, write: bool) void {
    const eq = std.mem.indexOfScalar(u8, text, '=') orelse return system.log("not NAME=FOLDER: {s}", .{text});
    const name = std.mem.trim(u8, text[0..eq], " \t");
    const folder = std.mem.trim(u8, text[eq + 1 ..], " \t");
    if (name.len == 0 or folder.len == 0 or cfg.count == cfg.shares.len) return;
    const root = system.Root.open(folder) catch |err| return system.log("{s}: {s}", .{ folder, zdos.message(err) });
    cfg.shares[cfg.count] = .{ .name = name, .root = root, .write = write };
    cfg.count += 1;
}

// At the first start
fn makeKey() zdos.Error!void {
    if (key.len > 0) return;
    var buf: [32]u8 = undefined;
    const path = confPath(&buf, "P9.KEY");
    var bytes: [16]u8 = undefined;
    zdos.randomBytes(&bytes);
    const text = std.fmt.bufPrint(&key_buf, "{s}\n", .{std.fmt.bytesToHex(bytes, .lower)}) catch unreachable;
    const f = zdos.open(path, .update) catch |err| if (err == error.NotFound) try zdos.open(path, .write) else return err;
    // For admins, who may set it:
    zdos.setOwner(path, 0, users.admins_gid) catch {};
    zdos.setMode(path, 0o660) catch {};
    f.seek(try f.size()) catch |err| {
        f.close();
        return err;
    };
    f.writeAll(text) catch |err| {
        f.close();
        return err;
    };
    try f.closeChecked();
    key = text[0 .. text.len - 1];
}

fn is(x: []const u8, name: []const u8) bool {
    return std.ascii.eqlIgnoreCase(x, name);
}

// CLIENTS: a task each, so none can take the others down

const most_tasks = 64;
const Task = struct { id: u32, token: u32 };
var tasks: [most_tasks]Task = undefined;
var running: usize = 0;

fn listen() zdos.Error!net.Socket {
    const s = try net.Socket.open(net.SocketType.stream);
    errdefer s.close();
    s.setOption(net.SocketOption.reuse_address, 1) catch {};
    try s.bind(.{ .port = cfg.port });
    try s.listen(64);
    try s.setOption(net.SocketOption.nonblocking, 1);
    return s;
}

fn serve(listener: net.Socket) void {
    var path_buf: [300]u8 = undefined;
    const path = zdos.programPath(&path_buf);
    while (!service.shouldStop()) {
        reap();
        if (running == cfg.most_clients) {
            zdos.sleep(100);
            continue;
        }
        var fds = [1]zdos.PollFd{.{ .handle = listener.handle, .events = zdos.Poll.in }};
        if (zdos.table().files.poll(&fds, 1, 500) <= 0) continue;
        const s = listener.accept(null) catch {
            zdos.sleep(50);
            continue;
        };
        start(path, s) catch |err| system.log("a client: {s}", .{zdos.message(err)});
        s.close();
    }
    listener.close();
    for (tasks[0..running]) |t| sys.signalSend(t.id, sys.Signal.term) catch {};
}

fn start(path: []const u8, s: net.Socket) zdos.Error!void {
    const token = zdos.table().files.share(s.handle);
    if (token == 0) return zdos.lastError();
    errdefer drop(token);
    var args: [32]u8 = undefined;
    const id = try sys.taskSpawnWith(path, std.fmt.bufPrint(&args, "-client {d}", .{token}) catch unreachable, .{});
    tasks[running] = .{ .id = id, .token = token };
    running += 1;
}

fn reap() void {
    var i: usize = 0;
    while (i < running) {
        if (sys.taskEnded(tasks[i].id) == null) {
            i += 1;
            continue;
        }
        _ = sys.taskWait(tasks[i].id) catch {};
        drop(tasks[i].token);
        running -= 1;
        tasks[i] = tasks[running];
    }
}

// A socket its task never took
fn drop(token: u32) void {
    var kind: u32 = 0;
    const h = zdos.table().files.claim(token, &kind);
    if (h >= 0) zdos.table().files.close(h);
}

fn client(token: []const u8) u8 {
    var kind: u32 = 0;
    const h = zdos.table().files.claim(std.fmt.parseInt(u32, token, 10) catch return 1, &kind);
    if (h < 0) return 1;
    const s: net.Socket = .{ .handle = h };
    defer s.close();
    if (kind != 1) return 1;
    load();
    if (!cfg.no_key and key.len < wire.least_key) return 1;
    // A client that hangs up mustn't end this without its log:
    const one: u64 = 1;
    zdos.table().signals.set_handler(null, 0, one << sys.Signal.pipe);
    system.prepare(s);
    session.Session.run(zdos.allocator, s, &.{
        .shares = cfg.shares[0..cfg.count],
        .key = if (cfg.no_key) null else key,
    }) catch {};
    return 0;
}
