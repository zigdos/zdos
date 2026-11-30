// COMZIG [port]: COM2 (or port: COM3, a USB adapter) from ZDOS's
// own API (files.serial), against com-tests.py on the port's other
// end: PING, its PONG back, an empty read at once, COM1 refused
// while it is the serial console
const std = @import("std");
const zdos = @import("zdos");

comptime {
    _ = zdos;
}

pub const zdos_api_version: u32 = 2;

fn line(f: zdos.File, buf: []u8) []const u8 {
    var n: usize = 0;
    while (n < buf.len) {
        const got = f.read(buf[n .. n + 1]) catch return buf[0..n];
        if (got == 0) break;
        n += 1;
        if (buf[n - 1] == '\n') break;
    }
    return std.mem.trimRight(u8, buf[0..n], "\r\n");
}

fn done(f: zdos.File, why: []const u8) u8 {
    var b: [96]u8 = undefined;
    const pass = why.len == 0;
    const t = std.fmt.bufPrint(&b, "DONE zig {s}{s}\r\n", .{ if (pass) "PASS" else "FAIL ", why }) catch "DONE zig FAIL\r\n";
    _ = f.write(t) catch {};
    zdos.print(t);
    return if (pass) 0 else 1;
}

pub fn main(args: []const u8) u8 {
    const trimmed = std.mem.trim(u8, args, " ");
    const name = if (trimmed.len > 0) trimmed else "COM2";
    const f = zdos.open(name, .update) catch {
        zdos.print("COMZIG: the port won't open\n");
        return 1;
    };
    defer f.close();
    var c = f.serial() catch return done(f, "no settings");
    c.baud = 9600;
    c.read_total_ms = 10000;
    c.read_interval_ms = -1;
    c.read_any = 0;
    f.setSerial(c) catch return done(f, "settings refused");
    const back = f.serial() catch return done(f, "no settings back");
    if (back.baud != 9600) return done(f, "speed not kept");
    _ = f.write("PING zig\r\n") catch return done(f, "write");
    var buf: [64]u8 = undefined;
    const reply = line(f, &buf);
    if (!std.mem.eql(u8, reply, "PONG zig")) return done(f, "no PONG");
    // nothing waiting: a read with no wait returns at once, empty
    c.read_total_ms = 0;
    f.setSerial(c) catch return done(f, "settings refused");
    const t0 = zdos.millis();
    const n = f.read(&buf) catch return done(f, "read");
    if (n != 0 or zdos.millis() - t0 > 500) return done(f, "read waited");
    // COM1: the serial console's while SERIAL= keeps it
    if (zdos.open("COM1", .update)) |c1| {
        c1.close();
        return done(f, "COM1 opened");
    } else |_| {}
    // one program's at a time: refused again
    if (zdos.open(name, .update)) |c2| {
        c2.close();
        return done(f, "opened twice");
    } else |_| {}
    return done(f, "");
}
