// COM PORTS: Windows' communications calls on ZDOS's ports
// (files->serial): COM1 ... COM4 opened by CreateFile, DCB settings,
// COMMTIMEOUTS (applied at each read), purging, the modem's lines,
// breaks, events (EV_RXCHAR, EV_TXEMPTY: waited for, as overlapped
// I/O completes at once here)
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const kern = @import("../kernel.zig");
const files = @import("files.zig");
const cc = kern.cc;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;

fn F() *const abi.FilesApi {
    return kern.api().files;
}

pub fn isPort(path: []const u8) bool {
    var p = path;
    if (p.len == 5 and p[4] == ':') p = p[0..4];
    return p.len == 4 and std.ascii.startsWithIgnoreCase(p, "COM") and p[3] >= '1' and p[3] <= '9';
}

fn portOf(h: HANDLE) ?*files.File {
    const f = files.fileOf(h) orelse return null;
    if (!f.com) {
        kern.setError(E.INVALID_HANDLE);
        return null;
    }
    return f;
}

fn get(f: *files.File) ?abi.SerialConfig {
    var c: abi.SerialConfig = .{};
    if (!F().serial(f.fd, abi.SerialOp.get, &c)) {
        _ = kern.fail();
        return null;
    }
    return c;
}

fn set(f: *files.File, c: *abi.SerialConfig) BOOL {
    c.size = @sizeOf(abi.SerialConfig);
    return if (F().serial(f.fd, abi.SerialOp.set, c)) 1 else kern.failWith(E.INVALID_PARAMETER);
}

// DCB: Windows' layout (28 bytes), its flags a bit field
pub const DCB = extern struct {
    DCBlength: DWORD = @sizeOf(DCB),
    BaudRate: DWORD = 115200,
    flags: DWORD = 1, // fBinary
    wReserved: u16 = 0,
    XonLim: u16 = 2048,
    XoffLim: u16 = 512,
    ByteSize: u8 = 8,
    Parity: u8 = 0, // as SerialConfig's
    StopBits: u8 = 0, // 0 one, 1 one and a half, 2 two
    XonChar: u8 = 0x11,
    XoffChar: u8 = 0x13,
    ErrorChar: u8 = 0,
    EofChar: u8 = 0,
    EvtChar: u8 = 0,
    wReserved1: u16 = 0,
};

// The flags' fields: fDtrControl bits 4-5, fRtsControl 12-13
const dtr_shift = 4;
const rts_shift = 12;

pub fn GetCommState(h: HANDLE, out: ?*anyopaque) callconv(cc) BOOL {
    const d: *DCB = @ptrCast(@alignCast(out orelse return kern.failWith(E.INVALID_PARAMETER)));
    const f = portOf(h) orelse return 0;
    const c = get(f) orelse return 0;
    var x: DCB = .{ .BaudRate = c.baud, .ByteSize = c.data_bits, .Parity = c.parity, .StopBits = if (c.stop_bits >= 2) (if (c.data_bits == 5) 1 else 2) else 0 };
    x.flags = 1 | @as(DWORD, @intFromBool(c.parity != 0)) << 1;
    x.flags |= @as(DWORD, @intFromBool(c.lines & 1 != 0)) << dtr_shift;
    x.flags |= @as(DWORD, @intFromBool(c.lines & 2 != 0)) << rts_shift;
    d.* = x;
    return 1;
}

pub fn SetCommState(h: HANDLE, in: ?*const anyopaque) callconv(cc) BOOL {
    const d: *const DCB = @ptrCast(@alignCast(in orelse return kern.failWith(E.INVALID_PARAMETER)));
    const f = portOf(h) orelse return 0;
    var c = get(f) orelse return 0;
    c.baud = d.BaudRate;
    c.data_bits = d.ByteSize;
    c.parity = d.Parity;
    c.stop_bits = if (d.StopBits == 0) 1 else 2;
    // DTR, RTS: on for ENABLE and HANDSHAKE (no handshake here):
    const dtr = (d.flags >> dtr_shift) & 3 != 0;
    const rts = (d.flags >> rts_shift) & 3 != 0;
    c.lines = @as(u32, @intFromBool(dtr)) | @as(u32, @intFromBool(rts)) << 1;
    return set(f, &c);
}

// COMMTIMEOUTS: kept per handle, turned into SerialConfig's read
// settings at each read (the multiplier counts the bytes asked for)
pub fn GetCommTimeouts(h: HANDLE, out: ?*[5]DWORD) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    const f = portOf(h) orelse return 0;
    o.* = f.timeouts;
    return 1;
}

pub fn SetCommTimeouts(h: HANDLE, in: ?*const [5]DWORD) callconv(cc) BOOL {
    const t = in orelse return kern.failWith(E.INVALID_PARAMETER);
    const f = portOf(h) orelse return 0;
    f.timeouts = t.*;
    return 1;
}

const MAXDWORD: DWORD = 0xFFFFFFFF;

pub fn beforeRead(f: *files.File, len: DWORD) void {
    const interval = f.timeouts[0];
    const mult = f.timeouts[1];
    const constant = f.timeouts[2];
    var c = get(f) orelse return;
    if (interval == MAXDWORD and mult == 0 and constant == 0) {
        // what is there, at once:
        c.read_total_ms = 0;
        c.read_interval_ms = -1;
        c.read_any = 0;
    } else if (interval == MAXDWORD and mult == MAXDWORD and constant > 0 and constant < MAXDWORD) {
        // the first byte waited for, up to constant:
        c.read_total_ms = @intCast(@min(constant, std.math.maxInt(i32)));
        c.read_interval_ms = -1;
        c.read_any = 1;
    } else {
        const total: u64 = @as(u64, mult) * len + constant;
        c.read_total_ms = if (total == 0) -1 else @intCast(@min(total, std.math.maxInt(i32)));
        c.read_interval_ms = if (interval == 0 or interval == MAXDWORD) -1 else @intCast(@min(interval, std.math.maxInt(i32)));
        c.read_any = 0;
    }
    _ = set(f, &c);
}

pub fn SetupComm(h: HANDLE, _: DWORD, _: DWORD) callconv(cc) BOOL {
    _ = portOf(h) orelse return 0;
    return 1;
}

const PURGE_TXABORT = 0x1;
const PURGE_RXABORT = 0x2;
const PURGE_TXCLEAR = 0x4;
const PURGE_RXCLEAR = 0x8;

pub fn PurgeComm(h: HANDLE, flags: DWORD) callconv(cc) BOOL {
    const f = portOf(h) orelse return 0;
    if (flags & (PURGE_TXABORT | PURGE_TXCLEAR) != 0) _ = F().serial(f.fd, abi.SerialOp.purge_tx, null);
    if (flags & (PURGE_RXABORT | PURGE_RXCLEAR) != 0) _ = F().serial(f.fd, abi.SerialOp.purge_rx, null);
    return 1;
}

// No line errors are counted: errors 0; COMSTAT: flags, the bytes
// waiting in and out
pub fn ClearCommError(h: HANDLE, errors: ?*DWORD, stat: ?*[3]DWORD) callconv(cc) BOOL {
    const f = portOf(h) orelse return 0;
    const c = get(f) orelse return 0;
    if (errors) |e| e.* = 0;
    if (stat) |s| s.* = .{ 0, c.rx_waiting, c.tx_waiting };
    return 1;
}

// MS_CTS_ON 0x10, MS_DSR_ON 0x20, MS_RING_ON 0x40, MS_RLSD_ON 0x80: as
// SerialConfig.lines has them
pub fn GetCommModemStatus(h: HANDLE, out: ?*DWORD) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    const f = portOf(h) orelse return 0;
    const c = get(f) orelse return 0;
    o.* = c.lines & 0xF0;
    return 1;
}

pub fn EscapeCommFunction(h: HANDLE, func: DWORD) callconv(cc) BOOL {
    const f = portOf(h) orelse return 0;
    switch (func) {
        8 => return SetCommBreak(h), // SETBREAK
        9 => return ClearCommBreak(h), // CLRBREAK
        1, 2 => return 1, // SETXOFF, SETXON: no software flow control
        3, 4, 5, 6 => {}, // SETRTS, CLRRTS, SETDTR, CLRDTR
        else => return kern.failWith(E.INVALID_PARAMETER),
    }
    var c = get(f) orelse return 0;
    switch (func) {
        3 => c.lines |= 2,
        4 => c.lines &= ~@as(u32, 2),
        5 => c.lines |= 1,
        6 => c.lines &= ~@as(u32, 1),
        else => {},
    }
    c.lines &= 3;
    return set(f, &c);
}

pub fn SetCommBreak(h: HANDLE) callconv(cc) BOOL {
    const f = portOf(h) orelse return 0;
    return if (F().serial(f.fd, abi.SerialOp.break_on, null)) 1 else kern.fail();
}

pub fn ClearCommBreak(h: HANDLE) callconv(cc) BOOL {
    const f = portOf(h) orelse return 0;
    return if (F().serial(f.fd, abi.SerialOp.break_off, null)) 1 else kern.fail();
}

pub fn TransmitCommChar(h: HANDLE, ch: u8) callconv(cc) BOOL {
    const f = portOf(h) orelse return 0;
    return if (F().write(f.fd, @ptrCast(&ch), 1) == 1) 1 else kern.fail();
}

// EVENTS: EV_RXCHAR 1 and EV_TXEMPTY 4 are told; the others never come
const EV_RXCHAR: DWORD = 0x1;
const EV_TXEMPTY: DWORD = 0x4;

pub fn SetCommMask(h: HANDLE, mask: DWORD) callconv(cc) BOOL {
    const f = portOf(h) orelse return 0;
    f.comm_mask = mask;
    return 1;
}

pub fn GetCommMask(h: HANDLE, out: ?*DWORD) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    const f = portOf(h) orelse return 0;
    o.* = f.comm_mask;
    return 1;
}

// Until one of the mask's events (an OVERLAPPED's too: done when this
// returns, its event set)
pub fn WaitCommEvent(h: HANDLE, out: ?*DWORD, ov: ?*zdos.kernel_api.OVERLAPPED) callconv(cc) BOOL {
    const f = portOf(h) orelse return 0;
    const mask = f.comm_mask & (EV_RXCHAR | EV_TXEMPTY);
    if (mask == 0) return kern.failWith(E.INVALID_PARAMETER);
    while (true) {
        const c = get(f) orelse return 0;
        var got: DWORD = 0;
        if (mask & EV_RXCHAR != 0 and c.rx_waiting > 0) got |= EV_RXCHAR;
        if (mask & EV_TXEMPTY != 0 and c.tx_waiting == 0) got |= EV_TXEMPTY;
        if (got != 0) {
            if (out) |o| o.* = got;
            if (ov) |o| {
                o.Internal = 0;
                o.InternalHigh = 0;
                if (o.hEvent != 0) _ = @import("sync.zig").SetEvent(o.hEvent);
            }
            return 1;
        }
        var fd = [1]abi.PollFd{.{ .handle = f.fd, .events = if (mask & EV_RXCHAR != 0) abi.Poll.in else 0 }};
        const r = F().poll(&fd, 1, if (mask & EV_TXEMPTY != 0) 10 else -1);
        if (r < 0) return kern.fail();
    }
}

// COMMPROP: what the ports can do (16550s: 50 to 115200 baud)
pub fn GetCommProperties(h: HANDLE, out: ?*anyopaque) callconv(cc) BOOL {
    const o: [*]u8 = @ptrCast(out orelse return kern.failWith(E.INVALID_PARAMETER));
    _ = portOf(h) orelse return 0;
    const v = [_]DWORD{ 0, 0, 4096, 4096, 0x10000000, 0x00000001, 0x00000001, 0x100, 0x3F, 0x10000, 0x000F, 0x1F07, 4096, 4096, 0, 0 };
    // wPacketLength, wPacketVersion (WORDs), then DWORDs:
    std.mem.writeInt(u16, o[0..2], 64, .little);
    std.mem.writeInt(u16, o[2..4], 2, .little);
    for (v[2..], 0..) |x, i| std.mem.writeInt(u32, (o + 4 + i * 4)[0..4], x, .little);
    return 1;
}

// BuildCommDCB: "baud=9600 parity=N data=8 stop=1" or "9600,n,8,1"
fn build(def: []const u8, d: *DCB) BOOL {
    var it = std.mem.tokenizeAny(u8, def, " ,:");
    var k: usize = 0;
    while (it.next()) |tok| : (k += 1) {
        var key: []const u8 = "";
        var val = tok;
        if (std.mem.indexOfScalar(u8, tok, '=')) |eq| {
            key = tok[0..eq];
            val = tok[eq + 1 ..];
        } else key = switch (k) {
            0 => "baud",
            1 => "parity",
            2 => "data",
            3 => "stop",
            else => continue,
        };
        if (std.ascii.startsWithIgnoreCase(key, "COM")) continue;
        if (std.ascii.eqlIgnoreCase(key, "baud")) {
            d.BaudRate = std.fmt.parseInt(DWORD, val, 10) catch return kern.failWith(E.INVALID_PARAMETER);
        } else if (std.ascii.eqlIgnoreCase(key, "parity")) {
            d.Parity = switch (std.ascii.toLower(if (val.len > 0) val[0] else 'n')) {
                'n' => 0,
                'o' => 1,
                'e' => 2,
                'm' => 3,
                's' => 4,
                else => return kern.failWith(E.INVALID_PARAMETER),
            };
        } else if (std.ascii.eqlIgnoreCase(key, "data")) {
            d.ByteSize = std.fmt.parseInt(u8, val, 10) catch return kern.failWith(E.INVALID_PARAMETER);
        } else if (std.ascii.eqlIgnoreCase(key, "stop")) {
            d.StopBits = if (std.mem.eql(u8, val, "1.5")) 1 else if (std.mem.eql(u8, val, "2")) 2 else 0;
        }
    }
    return 1;
}

pub fn BuildCommDCBA(def: ?[*:0]const u8, out: ?*anyopaque) callconv(cc) BOOL {
    const d: *DCB = @ptrCast(@alignCast(out orelse return kern.failWith(E.INVALID_PARAMETER)));
    return build(std.mem.span(def orelse return kern.failWith(E.INVALID_PARAMETER)), d);
}

pub fn BuildCommDCBW(def: ?[*:0]const u16, out: ?*anyopaque) callconv(cc) BOOL {
    const d: *DCB = @ptrCast(@alignCast(out orelse return kern.failWith(E.INVALID_PARAMETER)));
    var b: [128]u8 = undefined;
    return build(zdos.win32.fromWide(def orelse return kern.failWith(E.INVALID_PARAMETER), -1, &b), d);
}

comptime {
    std.debug.assert(@sizeOf(DCB) == 28);
}
