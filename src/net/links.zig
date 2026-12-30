// TCP for drivers (drv.Api). Signals don't end the waits:
// half a request would spoil the connection.
const std = @import("std");
const platform = @import("../platform.zig");
const abi = @import("../kernel/abi.zig");
const net = @import("net.zig");

const Socket = net.Socket;

pub fn open(host: []const u8, port: u16, timeout_ms: u32) ?*Socket {
    if (!net.active()) return null;
    awaitAddress();
    const addr = net.resolve(host) catch return null;
    const s = net.socket(true) catch return null;
    const O = abi.SocketOption;
    for ([_]u32{ O.nonblocking, O.no_delay, O.keepalive }) |o| net.setOption(s, o, 1) catch {};
    if (connect(s, addr, port, timeout_ms)) return s;
    net.release(s);
    return null;
}

// Just after startup DHCP is still at work
var address_by: ?u64 = null;

fn awaitAddress() void {
    const now = platform.clock.millis();
    if (address_by == null) address_by = now + 10_000;
    while (platform.clock.millis() < address_by.? and !net.hasAddress()) {
        const seen = net.news();
        net.waitOnly(null, 50, seen);
    }
}

fn connect(s: *Socket, addr: u32, port: u16, timeout_ms: u32) bool {
    net.connect(s, addr, port) catch |err| if (err != error.InProgress) return false;
    const end = platform.clock.millis() + timeout_ms;
    while (true) {
        const seen = net.news();
        const now = net.readiness(s, abi.Poll.out);
        if (now & (abi.Poll.err | abi.Poll.hup) != 0) return false;
        if (now & abi.Poll.out != 0) return true;
        if (!wait(s, end, seen)) return false;
    }
}

// All of data; false: the connection is lost
pub fn send(s: *Socket, data: []const u8, timeout_ms: u32) bool {
    var end = platform.clock.millis() + timeout_ms;
    var done: usize = 0;
    while (done < data.len) {
        const seen = net.news();
        const n = net.send(s, data[done..], .{ .dont_wait = true }, null) catch |err| blk: {
            if (err != error.WouldBlock) return false;
            break :blk 0;
        };
        done += n;
        if (n > 0) end = platform.clock.millis() + timeout_ms else if (!wait(s, end, seen)) return false;
    }
    return true;
}

// What has come, at least a byte; 0: nothing in time;
// null: the connection is lost
pub fn receive(s: *Socket, buf: []u8, timeout_ms: u32) ?usize {
    const end = platform.clock.millis() + timeout_ms;
    while (true) {
        const seen = net.news();
        if (net.recv(s, buf, .{ .dont_wait = true }, null)) |n| {
            return if (n == 0) null else n;
        } else |err| if (err != error.WouldBlock) return null;
        if (!wait(s, end, seen)) return 0;
    }
}

fn wait(s: *Socket, end: u64, seen: u32) bool {
    const now = platform.clock.millis();
    if (now >= end) return false;
    net.waitOnly(s, @intCast(@min(end - now, 50)), seen);
    return true;
}
