// ICMP ECHO (IPHLPAPI's IcmpSendEcho): ZDOS's ping, IPv4 only, one
// request and its answer per call, waited for. The data sent is
// ZDOS's ("abcdefghijklmnopqrstuvw" repeated, as Windows' PING
// sends), not RequestData's: a reply's Data is what came back. Of
// RequestOptions only the TTL counts.
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const s = zdos.ws2_api;
const core = @import("../ws2.zig");
const cc = w.cc;
const a = zdos.allocator;

const INVALID_HANDLE_VALUE = std.math.maxInt(usize);
const ERROR_NOT_ENOUGH_MEMORY = 8;
const ERROR_NOT_SUPPORTED = 50;
const ERROR_INVALID_PARAMETER = 87;
const ERROR_OPERATION_ABORTED = 995;
const IP_SUCCESS = 0;
const IP_BUF_TOO_SMALL = 11001;
const IP_DEST_HOST_UNREACHABLE = 11003;
const IP_PACKET_TOO_BIG = 11009;
const IP_REQ_TIMED_OUT = 11010;
const IP_TTL_EXPIRED_TRANSIT = 11013;
const IP_GENERAL_FAILURE = 11050;

// The most ZDOS's ping sends in one packet
const max_data = 1472;

const IP_OPTION_INFORMATION = s.IP_OPTION_INFORMATION;
const ICMP_ECHO_REPLY = s.ICMP_ECHO_REPLY;

comptime {
    std.debug.assert(@sizeOf(ICMP_ECHO_REPLY) == if (@sizeOf(usize) == 8) 40 else 28);
}

const tag: u32 = 0x504D4349; // "ICMP"
const Handle = struct { tag: u32 = tag, seq: u16 = 0 };

fn handleOf(h: usize) ?*Handle {
    if (h == 0 or h == INVALID_HANDLE_VALUE or h % @alignOf(Handle) != 0) return null;
    const p: *Handle = @ptrFromInt(h);
    return if (p.tag == tag) p else null;
}

pub fn IcmpCreateFile() callconv(cc) usize {
    const p = a.create(Handle) catch {
        core.setError(ERROR_NOT_ENOUGH_MEMORY);
        return INVALID_HANDLE_VALUE;
    };
    p.* = .{};
    return @intFromPtr(p);
}

pub fn Icmp6CreateFile() callconv(cc) usize {
    core.setError(ERROR_NOT_SUPPORTED);
    return INVALID_HANDLE_VALUE;
}

pub fn IcmpCloseHandle(h: usize) callconv(cc) w.BOOL {
    const p = handleOf(h) orelse {
        core.setError(ERROR_INVALID_PARAMETER);
        return 0;
    };
    p.tag = 0;
    a.destroy(p);
    return 1;
}

fn failWith(e: u32) u32 {
    core.setError(e);
    return 0;
}

// The reply count (0 or 1); 0 with the reason as the last error
fn echo(h: usize, dest: u32, size: u16, opts: ?*const IP_OPTION_INFORMATION, out: ?*anyopaque, out_size: u32, timeout: u32) u32 {
    const p = handleOf(h) orelse return failWith(ERROR_INVALID_PARAMETER);
    const buf: [*]u8 = @ptrCast(out orelse return failWith(ERROR_INVALID_PARAMETER));
    const head = @sizeOf(ICMP_ECHO_REPLY);
    if (out_size < head) return failWith(ERROR_INVALID_PARAMETER);
    if (out_size < head + @as(u32, size) + 8) return failWith(IP_BUF_TOO_SMALL);
    if (size > max_data) return failWith(IP_PACKET_TOO_BIG);
    const ttl: u8 = if (opts) |o| o.Ttl else 0;
    p.seq +%= 1;
    const to: [4]u8 = @bitCast(dest);
    const r: *align(1) ICMP_ECHO_REPLY = @ptrCast(buf);
    r.* = .{
        .Address = dest,
        .Status = IP_REQ_TIMED_OUT,
        .RoundTripTime = 0,
        .DataSize = 0,
        .Reserved = 0,
        .Data = buf + head,
        .Options = .{ .Ttl = 0, .Tos = 0, .Flags = 0, .OptionsSize = 0, .OptionsData = null },
    };
    const got = zdos.net.ping(to, p.seq, size, ttl, @max(timeout, 1)) catch |err| return failWith(switch (err) {
        error.TimedOut => IP_REQ_TIMED_OUT,
        error.NetworkDown => ERROR_NOT_SUPPORTED,
        error.OutOfMemory => ERROR_NOT_ENOUGH_MEMORY,
        error.Interrupted => ERROR_OPERATION_ABORTED,
        else => IP_GENERAL_FAILURE,
    });
    const P = zdos.net.PingResult;
    r.Address = @bitCast(got.from);
    r.RoundTripTime = got.rtt_ms;
    r.Options.Ttl = got.ttl;
    r.Status = switch (got.result) {
        P.reply => IP_SUCCESS,
        P.unreachable_ => IP_DEST_HOST_UNREACHABLE,
        else => IP_TTL_EXPIRED_TRANSIT,
    };
    if (got.result == P.reply) {
        // the echoed data, ZDOS's ping's pattern:
        const n: u16 = @intCast(@min(got.bytes, out_size - head));
        for (0..n) |k| buf[head + k] = 'a' + @as(u8, @intCast(k % 23));
        r.DataSize = n;
    }
    return 1;
}

pub fn IcmpSendEcho(h: usize, dest: u32, _: ?*const anyopaque, size: u16, opts: ?*const IP_OPTION_INFORMATION, out: ?*anyopaque, out_size: u32, timeout: u32) callconv(cc) u32 {
    return echo(h, dest, size, opts, out, out_size, timeout);
}

// Waited for only: with an event or an APC ERROR_NOT_SUPPORTED
pub fn IcmpSendEcho2(h: usize, event: usize, apc: ?*const anyopaque, _: ?*anyopaque, dest: u32, _: ?*const anyopaque, size: u16, opts: ?*const IP_OPTION_INFORMATION, out: ?*anyopaque, out_size: u32, timeout: u32) callconv(cc) u32 {
    if (event != 0 or apc != null) return failWith(ERROR_NOT_SUPPORTED);
    return echo(h, dest, size, opts, out, out_size, timeout);
}
