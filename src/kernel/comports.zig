// PROGRAMS' COM PORTS: the PC's 16550s at COM1-4 (x86 BIOS and
// metal; COM1 only while the serial console leaves it:
// SERIAL=off) and USB serial adapters (metal: the COM numbers
// the 16550s leave, platform.usb_serial), one program's at a
// time (its handle and their dup copies). By their interrupts
// and the task COMS (as the console's SERIAL:
// drivers/serial/buffered.zig), else polled.
const std = @import("std");
const builtin = @import("builtin");
const abi = @import("abi.zig");
const platform = @import("../platform.zig");
const tasks = @import("tasks.zig");
const events = @import("events.zig");

const has_uarts = @hasDecl(platform.serial, "routeComIrq") and (builtin.cpu.arch == .x86 or builtin.cpu.arch == .x86_64);
const has_usb = platform.has_usb_serial;
pub const available = has_uarts or has_usb;
const uart = if (has_uarts) @import("../drivers/serial/uart16550.zig") else struct {};
const Com = if (has_uarts) @import("../drivers/serial/buffered.zig").BufferedSized(uart.Uart, 4096, 4096) else void;
const usbs = if (has_usb) platform.usb_serial else struct {};
const UsbRef = if (has_usb) usbs.Ref else void;

const bases = [_]u16{ 0x3F8, 0x2F8, 0x3E8, 0x2E8 };
const lines = [_]u4{ 4, 3, 4, 3 };

pub const Port = struct {
    com: Com = undefined,
    usb: UsbRef = undefined,
    is_usb: bool = false,
    usb_seen: u32 = 0, // the adapter's bytes the task woke readers for
    n: u8, // 0: COM1
    refs: u32 = 1,
    cfg: abi.SerialConfig = .{},
    open: bool = false,
    // grows as the task brings bytes in; readers wait for it
    rx_seq: std.atomic.Value(u32) = .init(0),
    rx_waiters: tasks.WaitQueue = .{},
};

const max_ports = 9; // COM1-COM9
var ports: [max_ports]Port = undefined;
var used: [max_ports]bool = @splat(false);
var routed: [2]bool = .{ false, false }; // lines 3, 4
var task_on = false;
var news = std.atomic.Value(u32).init(0);
var news_waiters: tasks.WaitQueue = .{}; // the task, for news

pub const Error = error{ NotFound, AccessDenied, NotSupported };

// "COM1" ... "COM9" (a ':' after it too), "/dev/ttyS0" ... "8";
// "/dev/ttyUSB0", "/dev/ttyACM0" ...: the adapters in order
// (0xFF: no such)
pub fn portOf(path: []const u8) ?u8 {
    var p = path;
    if (p.len == 5 and p[4] == ':') p = p[0..4];
    if (p.len == 4 and std.ascii.startsWithIgnoreCase(p, "COM") and p[3] >= '1' and p[3] <= '9') return p[3] - '1';
    if (p.len == 10 and std.mem.startsWith(u8, p, "/dev/ttyS") and p[9] >= '0' and p[9] <= '8') return p[9] - '0';
    if (p.len == 12 and (std.mem.startsWith(u8, p, "/dev/ttyUSB") or std.mem.startsWith(u8, p, "/dev/ttyACM")) and std.ascii.isDigit(p[11])) {
        if (comptime !has_usb) return 0xFF;
        return usbs.nth(p[11] - '0') orelse 0xFF;
    }
    return null;
}

pub fn open(n: u8) Error!*Port {
    if (comptime !available) return error.NotSupported;
    if (n >= ports.len) return error.NotFound;
    if (platform.serial.consoleUses(n)) return error.AccessDenied;
    if (used[n]) return error.AccessDenied;
    const p = &ports[n];
    if (comptime !has_uarts) return openUsb(p, n);
    const u = (if (n < bases.len) uart.Uart.probe(bases[n]) else null) orelse return openUsb(p, n);
    used[n] = true;
    p.* = .{ .com = .{ .chip = u }, .n = n };
    apply(p, null);
    // by the interrupt once its line is routed and the task runs:
    const k: usize = lines[n] - 3;
    if (!routed[k] and tasks.active()) routed[k] = platform.serial.routeComIrq(lines[n], if (k == 0) &line3 else &line4);
    if (routed[k] and startTask()) p.com.startInterrupts(&wake);
    p.open = true;
    return p;
}

pub fn release(p: *Port) void {
    if (comptime !available) return;
    p.refs -= 1;
    if (p.refs > 0) return;
    if (has_usb and p.is_usb) {
        p.open = false;
        usbs.close(p.usb);
        used[p.n] = false;
        return;
    }
    if (comptime !has_uarts) return;
    // what was written goes out first (a second at most):
    const until = platform.clock.millis() + 1000;
    while (p.com.irq and p.com.waiting().tx > 0 and platform.clock.millis() < until) {
        if (!tasks.sleep(1)) break;
    }
    p.open = false;
    p.com.stop();
    const was = p.com.hold();
    p.com.chip.setLines(0);
    p.com.letGo(was);
    used[p.n] = false;
}

fn openUsb(p: *Port, n: u8) Error!*Port {
    if (comptime !has_usb) return error.NotFound;
    const ref = usbs.find(n) orelse return error.NotFound;
    if (!startTask()) return error.NotSupported;
    usbs.watch(&wake);
    if (!usbs.open(ref)) return error.AccessDenied;
    used[n] = true;
    p.* = .{ .usb = ref, .is_usb = true, .n = n };
    apply(p, null);
    p.usb_seen = usbs.waiting(ref);
    p.open = true;
    return p;
}

fn startTask() bool {
    if (task_on) return true;
    if (tasks.kernelTask(&taskMain, 0, "COMS", 20) == null) return false;
    task_on = true;
    return true;
}

// An interrupt (interrupts off): the line's open ports asked
fn line3() bool {
    return lineIrq(3);
}

fn line4() bool {
    return lineIrq(4);
}

fn lineIrq(line: u4) bool {
    var ours = false;
    for (ports[0..bases.len], 0..) |*p, i| {
        if (used[i] and !p.is_usb and lines[i] == line and p.open and p.com.irq and p.com.interrupt()) ours = true;
    }
    return ours;
}

fn wake() void {
    _ = news.fetchAdd(1, .release);
    tasks.wake(&news_waiters);
}

fn taskMain(_: usize) callconv(.c) noreturn {
    while (true) {
        const seen = news.load(.acquire);
        for (&ports, 0..) |*p, i| {
            if (!used[i] or !p.open) continue;
            if (has_usb and p.is_usb) {
                // bytes came, or the adapter went:
                const now = usbs.waiting(p.usb);
                if (now == p.usb_seen and usbs.present(p.usb)) continue;
                p.usb_seen = now;
                _ = p.rx_seq.fetchAdd(1, .release);
                tasks.wake(&p.rx_waiters);
                events.notify(p);
                continue;
            }
            if (comptime !has_uarts) continue;
            if (!p.com.irq) continue;
            const before = p.com.waiting().rx;
            p.com.service();
            if (p.com.waiting().rx != before) {
                _ = p.rx_seq.fetchAdd(1, .release);
                tasks.wake(&p.rx_waiters);
                events.notify(p); // poll's and event queues' waits
            }
        }
        _ = tasks.waitObjectSince(&news_waiters, null, &news, seen);
    }
}

// The chip as cfg says: the line only when it changed (not at each
// read's timeouts), under the port's lock: while DLAB is set the
// task's bytes would go into the divisor
fn apply(p: *Port, old: ?abi.SerialConfig) void {
    const c = p.cfg;
    if (has_usb and p.is_usb) {
        const o = old orelse abi.SerialConfig{ .baud = 0 };
        if (o.baud != c.baud or o.data_bits != c.data_bits or o.parity != c.parity or o.stop_bits != c.stop_bits) _ = usbs.setLine(p.usb, c.baud, c.data_bits, c.parity, c.stop_bits);
        if (old == null or o.lines & 3 != c.lines & 3) usbs.setLines(p.usb, @truncate(c.lines & 3));
        return;
    }
    if (comptime !has_uarts) return;
    const was = p.com.hold();
    defer p.com.letGo(was);
    const line_same = if (old) |o| o.baud == c.baud and o.data_bits == c.data_bits and o.parity == c.parity and o.stop_bits == c.stop_bits else false;
    if (!line_same) {
        const parity: uart.Uart.Parity = @enumFromInt(@min(c.parity, 4));
        p.com.chip.setLine(c.baud, c.data_bits, parity, c.stop_bits >= 2);
    }
    if (old == null or old.?.lines & 3 != c.lines & 3) p.com.chip.setLines(@truncate(c.lines & 3));
}

pub fn control(p: *Port, op: u32, cfg: ?*abi.SerialConfig) bool {
    if (comptime !available) return false;
    if (has_usb and p.is_usb) return usbControl(p, op, cfg);
    if (comptime !has_uarts) return false;
    switch (op) {
        abi.SerialOp.get => {
            const out = cfg orelse return false;
            var x = p.cfg;
            const w = p.com.waiting();
            x.rx_waiting = w.rx;
            x.tx_waiting = w.tx;
            x.lines = (p.cfg.lines & 3) | p.com.chip.status();
            const n = @min(out.size, @sizeOf(abi.SerialConfig));
            x.size = n;
            @memcpy(std.mem.asBytes(out)[0..n], std.mem.asBytes(&x)[0..n]);
        },
        abi.SerialOp.set => {
            const in = cfg orelse return false;
            if (in.size < @sizeOf(abi.SerialConfig)) return false;
            if (in.baud < 50 or in.baud > 115200 or in.data_bits < 5 or in.data_bits > 8 or in.parity > 4 or in.stop_bits < 1 or in.stop_bits > 2) return false;
            const old = p.cfg;
            p.cfg = in.*;
            p.cfg.size = @sizeOf(abi.SerialConfig);
            apply(p, old);
        },
        abi.SerialOp.purge_rx, abi.SerialOp.purge_tx => {
            const rx = op == abi.SerialOp.purge_rx;
            p.com.purge(rx, !rx);
            const was = p.com.hold();
            p.com.chip.clearFifos(rx, !rx);
            p.com.letGo(was);
        },
        abi.SerialOp.break_on, abi.SerialOp.break_off => {
            const was = p.com.hold();
            p.com.chip.setBreak(op == abi.SerialOp.break_on);
            p.com.letGo(was);
        },
        else => return false,
    }
    return true;
}

fn usbControl(p: *Port, op: u32, cfg: ?*abi.SerialConfig) bool {
    switch (op) {
        abi.SerialOp.get => {
            const out = cfg orelse return false;
            var x = p.cfg;
            x.rx_waiting = usbs.waiting(p.usb);
            x.tx_waiting = 0; // writes wait until sent
            x.lines = (p.cfg.lines & 3) | usbs.status(p.usb);
            const n = @min(out.size, @sizeOf(abi.SerialConfig));
            x.size = n;
            @memcpy(std.mem.asBytes(out)[0..n], std.mem.asBytes(&x)[0..n]);
        },
        abi.SerialOp.set => {
            const in = cfg orelse return false;
            if (in.size < @sizeOf(abi.SerialConfig)) return false;
            if (in.baud < 50 or in.baud > 3_000_000 or in.data_bits < 5 or in.data_bits > 8 or in.parity > 4 or in.stop_bits < 1 or in.stop_bits > 2) return false;
            const old = p.cfg;
            p.cfg = in.*;
            p.cfg.size = @sizeOf(abi.SerialConfig);
            apply(p, old);
        },
        abi.SerialOp.purge_rx, abi.SerialOp.purge_tx => {
            const rx = op == abi.SerialOp.purge_rx;
            usbs.purge(p.usb, rx, !rx);
            p.usb_seen = usbs.waiting(p.usb);
        },
        abi.SerialOp.break_on, abi.SerialOp.break_off => usbs.setBreak(p.usb, op == abi.SerialOp.break_on),
        else => return false,
    }
    return true;
}

// Polled: the chip's FIFO into the buffer as the task would
fn poll(p: *Port) void {
    if (p.com.irq) return;
    while (p.com.chip.received()) |c| {
        if (p.com.rx_head -% p.com.rx_tail < p.com.rx.len) {
            p.com.rx[p.com.rx_head % p.com.rx.len] = c;
            p.com.rx_head +%= 1;
        }
    }
}

fn take(p: *Port, out: []u8) usize {
    if (has_usb and p.is_usb) {
        const n = usbs.take(p.usb, out);
        p.usb_seen = usbs.waiting(p.usb);
        return n;
    }
    if (comptime !has_uarts) return 0;
    if (!p.com.irq) {
        poll(p);
        var n: usize = 0;
        while (n < out.len and p.com.rx_tail != p.com.rx_head) : (n += 1) {
            out[n] = p.com.rx[p.com.rx_tail % p.com.rx.len];
            p.com.rx_tail +%= 1;
        }
        return n;
    }
    var n: usize = 0;
    while (n < out.len) : (n += 1) out[n] = p.com.get() orelse break;
    return n;
}

pub const ReadError = error{Interrupted};

// As SerialConfig says: len bytes, or a timeout (see abi.zig)
pub fn read(p: *Port, out: []u8) ReadError!usize {
    if (comptime !available) return 0;
    if (out.len == 0) return 0;
    const c = p.cfg;
    const start = platform.clock.millis();
    var last = start;
    var n: usize = 0;
    while (true) {
        const seen = p.rx_seq.load(.acquire);
        const got = take(p, out[n..]);
        if (got > 0) last = platform.clock.millis();
        n += got;
        if (n == out.len) return n;
        if (n > 0 and c.read_any != 0) return n;
        if (has_usb and p.is_usb and !usbs.present(p.usb)) return n; // unplugged
        const now = platform.clock.millis();
        var wait: ?u32 = null;
        if (c.read_total_ms >= 0) {
            const end = start + @as(u64, @intCast(c.read_total_ms));
            if (now >= end) return n;
            wait = @intCast(end - now);
        }
        if (n > 0 and c.read_interval_ms >= 0) {
            const end = last + @as(u64, @intCast(c.read_interval_ms));
            if (now >= end) return n;
            const left: u32 = @intCast(end - now);
            wait = if (wait) |x| @min(x, left) else left;
        }
        if (byIrq(p)) {
            if (!tasks.waitObjectSince(&p.rx_waiters, wait, &p.rx_seq, seen)) return error.Interrupted;
        } else {
            // polled: a millisecond at a time (a 16-byte FIFO holds
            // about 1.4 ms at 115200 baud)
            if (!tasks.sleep(1)) return error.Interrupted;
        }
    }
}

fn byIrq(p: *Port) bool {
    if (has_usb and p.is_usb) return true;
    if (comptime !has_uarts) return false;
    return p.com.irq;
}

// An adapter's: sent when it returns (0: it is gone)
pub fn write(p: *Port, data: []const u8) usize {
    if (comptime !available) return 0;
    if (has_usb and p.is_usb) return usbs.write(p.usb, data) orelse 0;
    if (comptime !has_uarts) return 0;
    for (data) |b| p.com.put(b);
    return data.len;
}

// poll's: something to read, room to write
pub fn readable(p: *Port) bool {
    if (comptime !available) return false;
    if (has_usb and p.is_usb) return usbs.waiting(p.usb) > 0 or !usbs.present(p.usb);
    if (comptime !has_uarts) return false;
    if (!p.com.irq) poll(p);
    return p.com.waiting().rx > 0;
}

pub fn writable(p: *Port) bool {
    if (comptime !available) return false;
    if (has_usb and p.is_usb) return true;
    if (comptime !has_uarts) return false;
    return p.com.hasRoom();
}
