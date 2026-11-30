// DNSAPI: DnsQuery for A records through ZDOS's resolver (an
// address as written, localhost, HOSTS.CFG, then DNS), one record
// per name, its TTL not known (0). No IPv6: AAAA DNS_INFO_NO_RECORDS
// for a name that exists; other types ERROR_NOT_SUPPORTED. A record
// is one block (its name after it); DnsRecordListFree frees them.
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const cc = w.cc;
const a = zdos.allocator;

const ERROR_SUCCESS = 0;
const ERROR_NOT_ENOUGH_MEMORY = 8;
const ERROR_NOT_SUPPORTED = 50;
const ERROR_INVALID_PARAMETER = 87;
const ERROR_TIMEOUT = 1460;
const DNS_ERROR_RCODE_SERVER_FAILURE = 9002;
const DNS_ERROR_RCODE_NAME_ERROR = 9003;
const DNS_INFO_NO_RECORDS = 9501;
const DNS_ERROR_NO_DNS_SERVERS = 9852;

const DNS_TYPE_A = 1;
const DNS_TYPE_AAAA = 28;
const DnsFreeFlat = 0;
const DnsFreeRecordList = 1;

const Charset = enum(u32) { unicode = 1, utf8 = 2, ansi = 3 };

const DNS_RECORD = zdos.ws2_api.DNS_RECORD;

comptime {
    std.debug.assert(@offsetOf(DNS_RECORD, "Data") == if (@sizeOf(usize) == 8) 32 else 24);
}

// A block with its size before it
fn alloc(size: usize) ?[*]u8 {
    const m = a.alignedAlloc(u8, 16, size + 16) catch return null;
    @memset(m, 0);
    std.mem.writeInt(usize, m[0..@sizeOf(usize)], size + 16, .little);
    return m.ptr + 16;
}

fn free(p: *anyopaque) void {
    const q: [*]align(16) u8 = @alignCast(@as([*]u8, @ptrCast(p)) - 16);
    a.free(q[0..std.mem.readInt(usize, q[0..@sizeOf(usize)], .little)]);
}

// The answer section's A record for name (UTF-8), its name in set
fn record(name: []const u8, ip: [4]u8, set: Charset) ?*DNS_RECORD {
    const wide = set == .unicode;
    const name_size = if (wide) (name.len + 1) * 2 else name.len + 1;
    const m = alloc(@sizeOf(DNS_RECORD) + name_size) orelse return null;
    const r: *DNS_RECORD = @ptrCast(@alignCast(m));
    const at = m + @sizeOf(DNS_RECORD);
    if (wide) {
        const units: [*]u16 = @ptrCast(@alignCast(at));
        _ = w.toWide(name, units[0 .. name.len + 1]);
    } else @memcpy(at[0..name.len], name);
    r.pName = at;
    r.wType = DNS_TYPE_A;
    r.wDataLength = 4;
    // DnsSectionAnswer, the name's character set:
    r.Flags = 1 | @intFromEnum(set) << 3;
    @memcpy(r.Data[0..4], &ip);
    return r;
}

fn query(name: []const u8, kind: u16, out: ?*?*DNS_RECORD, set: Charset) i32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    o.* = null;
    const n = std.mem.trimRight(u8, name, ".");
    if (n.len == 0) return ERROR_INVALID_PARAMETER;
    if (kind != DNS_TYPE_A and kind != DNS_TYPE_AAAA) return ERROR_NOT_SUPPORTED;
    const local = std.ascii.eqlIgnoreCase(n, "localhost");
    const ip = if (local) [4]u8{ 127, 0, 0, 1 } else zdos.net.resolve(n) catch |err| return switch (err) {
        error.HostNotFound => DNS_ERROR_RCODE_NAME_ERROR,
        error.TimedOut => ERROR_TIMEOUT,
        error.NetworkDown => DNS_ERROR_NO_DNS_SERVERS,
        error.OutOfMemory => ERROR_NOT_ENOUGH_MEMORY,
        error.InvalidArgument, error.InvalidName, error.NameTooLong => ERROR_INVALID_PARAMETER,
        else => DNS_ERROR_RCODE_SERVER_FAILURE,
    };
    if (kind == DNS_TYPE_AAAA) return DNS_INFO_NO_RECORDS;
    o.* = record(n, ip, set) orelse return ERROR_NOT_ENOUGH_MEMORY;
    return ERROR_SUCCESS;
}

pub fn DnsQuery_W(name: ?[*:0]const u16, kind: u16, _: u32, _: ?*anyopaque, out: ?*?*DNS_RECORD, _: ?*?*anyopaque) callconv(cc) i32 {
    var buf: [1024]u8 = undefined;
    return query(w.fromWide(name orelse return ERROR_INVALID_PARAMETER, -1, &buf), kind, out, .unicode);
}

pub fn DnsQuery_A(name: ?[*:0]const u8, kind: u16, _: u32, _: ?*anyopaque, out: ?*?*DNS_RECORD, _: ?*?*anyopaque) callconv(cc) i32 {
    return query(std.mem.span(name orelse return ERROR_INVALID_PARAMETER), kind, out, .ansi);
}

pub fn DnsQuery_UTF8(name: ?[*:0]const u8, kind: u16, _: u32, _: ?*anyopaque, out: ?*?*DNS_RECORD, _: ?*?*anyopaque) callconv(cc) i32 {
    return query(std.mem.span(name orelse return ERROR_INVALID_PARAMETER), kind, out, .utf8);
}

pub fn DnsRecordListFree(list: ?*DNS_RECORD, _: u32) callconv(cc) void {
    var p = list;
    while (p) |r| {
        p = r.pNext;
        free(r);
    }
}

pub fn DnsFree(p: ?*anyopaque, kind: u32) callconv(cc) void {
    const q = p orelse return;
    if (kind == DnsFreeRecordList) return DnsRecordListFree(@ptrCast(@alignCast(q)), kind);
    if (kind == DnsFreeFlat) free(q);
}
