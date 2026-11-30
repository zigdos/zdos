// UUIDS (rpcrt4's) and ACCESSIBILITY (oleacc's): no accessibility
// server, so no object of a window's is ever given out
const std = @import("std");
const zdos = @import("zdos");
const ole = @import("../ole.zig");
const o = zdos.ole_api;
const GUID = o.GUID;
const HRESULT = o.HRESULT;
const cc = zdos.win32.cc;
const a = zdos.allocator;

const RPC_S_OK: i32 = 0;
const RPC_S_OUT_OF_MEMORY: i32 = 14;
const RPC_S_INVALID_STRING_UUID: i32 = 1705;
const E_NOTIMPL = zdos.win32.E_NOTIMPL;
const E_INVALIDARG = zdos.win32.E_INVALIDARG;

pub fn UuidCreate(out: ?*GUID) callconv(cc) i32 {
    _ = ole.CoCreateGuid(out orelse return RPC_S_OK);
    return RPC_S_OK;
}

// Random too: no MAC address in it (RPC_S_OK, not UUID_LOCAL_ONLY)
pub fn UuidCreateSequential(out: ?*GUID) callconv(cc) i32 {
    return UuidCreate(out);
}

pub fn UuidCreateNil(out: ?*GUID) callconv(cc) i32 {
    if (out) |g| g.* = std.mem.zeroes(GUID);
    return RPC_S_OK;
}

fn bytes(g: *const GUID) [16]u8 {
    var b: [16]u8 = undefined;
    std.mem.writeInt(u32, b[0..4], g.Data1, .big);
    std.mem.writeInt(u16, b[4..6], g.Data2, .big);
    std.mem.writeInt(u16, b[6..8], g.Data3, .big);
    b[8..16].* = g.Data4;
    return b;
}

// A null UUID is the nil one
fn of(g: ?*const GUID) [16]u8 {
    return if (g) |x| bytes(x) else @splat(0);
}

pub fn UuidIsNil(g: ?*const GUID, st: ?*i32) callconv(cc) i32 {
    if (st) |s| s.* = RPC_S_OK;
    return @intFromBool(std.mem.allEqual(u8, &of(g), 0));
}

pub fn UuidEqual(x: ?*const GUID, y: ?*const GUID, st: ?*i32) callconv(cc) i32 {
    if (st) |s| s.* = RPC_S_OK;
    return @intFromBool(std.mem.eql(u8, &of(x), &of(y)));
}

// -1, 0, 1 by the fields in order
pub fn UuidCompare(x: ?*const GUID, y: ?*const GUID, st: ?*i32) callconv(cc) i32 {
    if (st) |s| s.* = RPC_S_OK;
    return switch (std.mem.order(u8, &of(x), &of(y))) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    };
}

// "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx", lower case, no braces
fn text(g: *const GUID) [36]u8 {
    const b = bytes(g);
    var t: [36]u8 = undefined;
    var n: usize = 0;
    for (b, 0..) |x, i| {
        if (i == 4 or i == 6 or i == 8 or i == 10) {
            t[n] = '-';
            n += 1;
        }
        _ = std.fmt.bufPrint(t[n..][0..2], "{x:0>2}", .{x}) catch unreachable;
        n += 2;
    }
    return t;
}

pub fn UuidToStringW(g: ?*const GUID, out: ?*?[*:0]u16) callconv(cc) i32 {
    const r = out orelse return RPC_S_OK;
    const t = text(g orelse &std.mem.zeroes(GUID));
    const s = a.allocSentinel(u16, 36, 0) catch return RPC_S_OUT_OF_MEMORY;
    for (t, 0..) |c, i| s[i] = c;
    r.* = s.ptr;
    return RPC_S_OK;
}

pub fn UuidToStringA(g: ?*const GUID, out: ?*?[*:0]u8) callconv(cc) i32 {
    const r = out orelse return RPC_S_OK;
    const t = text(g orelse &std.mem.zeroes(GUID));
    const s = a.dupeZ(u8, &t) catch return RPC_S_OUT_OF_MEMORY;
    r.* = s.ptr;
    return RPC_S_OK;
}

// A null or empty string: the nil UUID
fn parse(comptime T: type, s: ?[*:0]const T, out: ?*GUID) i32 {
    const g = out orelse return RPC_S_INVALID_STRING_UUID;
    const p = s orelse {
        g.* = std.mem.zeroes(GUID);
        return RPC_S_OK;
    };
    const t = std.mem.span(p);
    if (t.len == 0) {
        g.* = std.mem.zeroes(GUID);
        return RPC_S_OK;
    }
    if (t.len != 36) return RPC_S_INVALID_STRING_UUID;
    var b: [16]u8 = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (i < 36) {
        if (i == 8 or i == 13 or i == 18 or i == 23) {
            if (t[i] != '-') return RPC_S_INVALID_STRING_UUID;
            i += 1;
            continue;
        }
        const hi = std.fmt.charToDigit(std.math.cast(u8, t[i]) orelse return RPC_S_INVALID_STRING_UUID, 16) catch return RPC_S_INVALID_STRING_UUID;
        const lo = std.fmt.charToDigit(std.math.cast(u8, t[i + 1]) orelse return RPC_S_INVALID_STRING_UUID, 16) catch return RPC_S_INVALID_STRING_UUID;
        b[n] = hi << 4 | lo;
        n += 1;
        i += 2;
    }
    g.* = .{
        .Data1 = std.mem.readInt(u32, b[0..4], .big),
        .Data2 = std.mem.readInt(u16, b[4..6], .big),
        .Data3 = std.mem.readInt(u16, b[6..8], .big),
        .Data4 = b[8..16].*,
    };
    return RPC_S_OK;
}

pub fn UuidFromStringW(s: ?[*:0]const u16, out: ?*GUID) callconv(cc) i32 {
    return parse(u16, s, out);
}

pub fn UuidFromStringA(s: ?[*:0]const u8, out: ?*GUID) callconv(cc) i32 {
    return parse(u8, s, out);
}

pub fn RpcStringFreeW(s: ?*?[*:0]u16) callconv(cc) i32 {
    const r = s orelse return RPC_S_OK;
    if (r.*) |p| a.free(std.mem.span(p));
    r.* = null;
    return RPC_S_OK;
}

pub fn RpcStringFreeA(s: ?*?[*:0]u8) callconv(cc) i32 {
    const r = s orelse return RPC_S_OK;
    if (r.*) |p| a.free(std.mem.span(p));
    r.* = null;
    return RPC_S_OK;
}

// ACCESSIBILITY

pub fn CreateStdAccessibleObject(_: usize, _: i32, _: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |p| p.* = null;
    return E_NOTIMPL;
}

pub fn AccessibleObjectFromWindow(_: usize, _: u32, _: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |p| p.* = null;
    return E_NOTIMPL;
}

pub fn AccessibleChildren(_: ?*anyopaque, _: i32, _: i32, _: ?*anyopaque, got: ?*i32) callconv(cc) HRESULT {
    if (got) |g| g.* = 0;
    return E_NOTIMPL;
}

// No object for WM_GETOBJECT to answer with
pub fn LresultFromObject(_: ?*const GUID, _: usize, _: ?*anyopaque) callconv(cc) isize {
    return E_INVALIDARG;
}

pub fn ObjectFromLresult(_: isize, _: ?*const GUID, _: usize, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |p| p.* = null;
    return E_INVALIDARG;
}
