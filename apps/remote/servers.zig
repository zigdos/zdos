// Saved servers: [server] sections of a file in HOME
const std = @import("std");
const app = @import("app.zig");
const zdos = @import("../zdos/zdos.zig");
const link = app.link;

pub const Text = struct {
    buf: [300]u8 = undefined,
    len: usize = 0,

    pub fn get(x: *const Text) []const u8 {
        return x.buf[0..x.len];
    }

    pub fn set(x: *Text, v: []const u8) void {
        x.len = @min(v.len, x.buf.len);
        @memcpy(x.buf[0..x.len], v[0..x.len]);
    }
};

pub const Server = struct {
    name: Text = .{},
    host: Text = .{},
    port: u16 = link.port,
    user: Text = .{},
    key: Text = .{}, // a file, or the key itself
    dir: Text = .{}, // opened first; empty: the home
    given: bool = false, // by the command line, not saved

    pub fn label(sv: *const Server, buf: []u8) []const u8 {
        if (sv.name.len > 0) return sv.name.get();
        if (sv.user.len == 0) return sv.host.get();
        return std.fmt.bufPrint(buf, "{s}@{s}", .{ sv.user.get(), sv.host.get() }) catch sv.host.get();
    }
};

pub const max = 64;
pub var list: [max]Server = undefined;
pub var count: usize = 0;
pub var icons = false; // the list's view

pub fn all() []Server {
    return list[0..count];
}

fn path(buf: []u8) []const u8 {
    return app.join(buf, app.home, link.config);
}

pub fn load() void {
    count = 0;
    var pb: [400]u8 = undefined;
    var buf: [32 * 1024]u8 = undefined;
    const text = app.readFile(path(&pb), &buf) orelse return;
    var section: enum { none, options, server } = .none;
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (line.len == 0 or line[0] == ';') continue;
        if (line[0] == '[') {
            section = .none;
            if (std.ascii.eqlIgnoreCase(line, "[options]")) section = .options;
            if (std.ascii.eqlIgnoreCase(line, "[server]") and count < max) {
                list[count] = .{};
                count += 1;
                section = .server;
            }
            continue;
        }
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const key = std.mem.trim(u8, line[0..eq], " \t");
        const val = std.mem.trim(u8, line[eq + 1 ..], " \t");
        const is = std.ascii.eqlIgnoreCase;
        switch (section) {
            .options => if (is(key, "view")) {
                icons = is(val, "icons");
            },
            .server => {
                const sv = &list[count - 1];
                if (is(key, "name")) sv.name.set(val) else if (is(key, "host")) sv.host.set(val) else if (is(key, "port")) {
                    sv.port = std.fmt.parseInt(u16, val, 10) catch link.port;
                } else if (is(key, "user")) sv.user.set(val) else if (is(key, "key")) sv.key.set(val) else if (is(key, "folder")) sv.dir.set(val);
            },
            .none => {},
        }
    }
    // Sections without a host are dropped:
    var k: usize = 0;
    for (list[0..count]) |sv| {
        if (sv.host.len == 0) continue;
        list[k] = sv;
        k += 1;
    }
    count = k;
}

pub fn save() void {
    var pb: [400]u8 = undefined;
    const f = app.local.openPrivate(path(&pb)) catch return;
    defer f.close();
    var lb: [1500]u8 = undefined;
    f.writeAll(std.fmt.bufPrint(&lb, "[options]\nview={s}\n", .{if (icons) "icons" else "details"}) catch return) catch return;
    for (all()) |*sv| {
        if (sv.given) continue;
        const head = std.fmt.bufPrint(&lb, "\n[server]\nname={s}\nhost={s}\nport={d}\nuser={s}\n", .{ sv.name.get(), sv.host.get(), sv.port, sv.user.get() }) catch continue;
        f.writeAll(head) catch return;
        if (sv.key.len > 0) f.writeAll(std.fmt.bufPrint(&lb, "key={s}\n", .{sv.key.get()}) catch "") catch return;
        if (sv.dir.len > 0) f.writeAll(std.fmt.bufPrint(&lb, "folder={s}\n", .{sv.dir.get()}) catch "") catch return;
    }
}

pub fn add(sv: Server) ?usize {
    if (count == max) return null;
    list[count] = sv;
    count += 1;
    if (!sv.given) save();
    return count - 1;
}

pub fn find(host: []const u8, port: u16) ?usize {
    for (all(), 0..) |*sv, i| {
        if (sv.port == port and std.ascii.eqlIgnoreCase(sv.host.get(), host)) return i;
    }
    return null;
}

pub fn remove(i: usize) void {
    if (i >= count) return;
    std.mem.copyForwards(Server, list[i .. count - 1], list[i + 1 .. count]);
    count -= 1;
    save();
}
