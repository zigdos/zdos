// The connection to a server
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const net = @import("../zdos/net.zig");
const Option = net.SocketOption;

pub const random = zdos.randomBytes;

pub const Socket = struct {
    s: net.Socket,

    pub fn connect(host: []const u8, port: u16, ms: u32) error{NoAnswer}!Socket {
        return .{ .s = open(host, port, ms) catch return error.NoAnswer };
    }

    fn open(host: []const u8, port: u16, ms: u32) zdos.Error!net.Socket {
        const address = try net.resolve(host);
        const s = try net.Socket.open(net.SocketType.stream);
        errdefer s.close();
        try s.setOption(Option.nonblocking, 1);
        s.connect(.{ .addr = address, .port = port }) catch |err| if (err != error.InProgress) return err;
        var fds = [1]zdos.PollFd{.{ .handle = s.handle, .events = zdos.Poll.out }};
        if (zdos.table().files.poll(&fds, 1, @intCast(ms)) <= 0) return error.TimedOut;
        try s.setOption(Option.nonblocking, 0);
        s.setOption(Option.no_delay, 1) catch {};
        s.setOption(Option.keepalive, 1) catch {};
        return s;
    }

    // How long an answer may take
    pub fn setTimeout(c: Socket, ms: u32) void {
        for ([_]u32{ Option.recv_timeout, Option.send_timeout }) |o| c.s.setOption(o, ms) catch {};
    }

    pub fn send(c: Socket, data: []const u8) error{Lost}!void {
        c.s.sendAll(data) catch return error.Lost;
    }

    pub fn receive(c: Socket, buf: []u8) error{Lost}!void {
        var n: usize = 0;
        while (n < buf.len) {
            const k = c.s.recv(buf[n..]) catch return error.Lost;
            if (k == 0) return error.Lost;
            n += k;
        }
    }

    pub fn close(c: Socket) void {
        c.s.close();
    }
};
