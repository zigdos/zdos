// DDE and WinHelp (USER32's)
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const cc = w.cc;
const HWND = w.HWND;
const BOOL = w.BOOL;
const UINT = w.UINT;
const DWORD = w.DWORD;
const LPARAM = w.LPARAM;
const a = zdos.allocator;

// No help viewer: HELP_QUIT (2) succeeds, the rest fails
pub fn WinHelpA(_: HWND, _: ?[*:0]const u8, cmd: UINT, _: usize) callconv(cc) BOOL {
    return @intFromBool(cmd == 2);
}

pub fn WinHelpW(h: HWND, _: ?[*:0]const u16, cmd: UINT, data: usize) callconv(cc) BOOL {
    return WinHelpA(h, null, cmd, data);
}

// DDE: string handles are real; no conversation ever starts, as on
// a Windows with no DDE server running

const DMLERR_NO_ERROR = 0;
const DMLERR_NO_CONV_ESTABLISHED = 0x400A;
const DMLERR_INVALIDPARAMETER = 0x4006;

var dde_error: u32 = DMLERR_NO_ERROR;
// string handles: UTF-8 text and a count of who keeps it
const Str = struct { text: []u8, refs: u32 };
var strings: std.ArrayListUnmanaged(?Str) = .empty;

pub fn DdeInitializeA(inst: ?*DWORD, _: ?*const anyopaque, _: DWORD, _: DWORD) callconv(cc) u32 {
    const p = inst orelse return DMLERR_INVALIDPARAMETER;
    p.* = 1;
    return DMLERR_NO_ERROR;
}

pub fn DdeInitializeW(inst: ?*DWORD, f: ?*const anyopaque, cmd: DWORD, res: DWORD) callconv(cc) u32 {
    return DdeInitializeA(inst, f, cmd, res);
}

pub fn DdeUninitialize(_: DWORD) callconv(cc) BOOL {
    return 1;
}

pub fn DdeGetLastError(_: DWORD) callconv(cc) u32 {
    defer dde_error = DMLERR_NO_ERROR;
    return dde_error;
}

// An HSZ: its index + 1
fn newString(t: []const u8) usize {
    const copy = a.dupe(u8, t) catch return 0;
    for (strings.items, 0..) |*x, i| if (x.* == null) {
        x.* = .{ .text = copy, .refs = 1 };
        return i + 1;
    };
    strings.append(a, .{ .text = copy, .refs = 1 }) catch {
        a.free(copy);
        return 0;
    };
    return strings.items.len;
}

pub fn DdeCreateStringHandleA(_: DWORD, s: ?[*:0]const u8, _: i32) callconv(cc) usize {
    return newString(std.mem.span(s orelse return 0));
}

pub fn DdeCreateStringHandleW(_: DWORD, s: ?[*:0]const u16, _: i32) callconv(cc) usize {
    const p = s orelse return 0;
    var buf: [1024]u8 = undefined;
    return newString(w.fromWide(p, @intCast(@min(std.mem.len(p), 255)), &buf));
}

fn entryOf(h: usize) ?*Str {
    if (h == 0 or h > strings.items.len) return null;
    if (strings.items[h - 1]) |*e| return e;
    return null;
}

fn stringOf(h: usize) ?[]u8 {
    return (entryOf(h) orelse return null).text;
}

pub fn DdeKeepStringHandle(_: DWORD, h: usize) callconv(cc) BOOL {
    const e = entryOf(h) orelse return 0;
    e.refs += 1;
    return 1;
}

pub fn DdeFreeStringHandle(_: DWORD, h: usize) callconv(cc) BOOL {
    const e = entryOf(h) orelse return 0;
    e.refs -= 1;
    if (e.refs > 0) return 1;
    a.free(e.text);
    strings.items[h - 1] = null;
    return 1;
}

pub fn DdeQueryStringA(_: DWORD, h: usize, out: ?[*]u8, max: DWORD, _: i32) callconv(cc) DWORD {
    const s = stringOf(h) orelse return 0;
    const o = out orelse return @intCast(s.len);
    if (max == 0) return @intCast(s.len);
    const k = @min(s.len, max - 1);
    @memcpy(o[0..k], s[0..k]);
    o[k] = 0;
    return @intCast(k);
}

pub fn DdeQueryStringW(_: DWORD, h: usize, out: ?[*]u16, max: DWORD, _: i32) callconv(cc) DWORD {
    const s = stringOf(h) orelse return 0;
    var ws: [1024]u16 = undefined;
    const n = w.toWide(s, &ws);
    const o = out orelse return @intCast(n);
    if (max == 0) return @intCast(n);
    const k = @min(n, max - 1);
    @memcpy(o[0..k], ws[0..k]);
    o[k] = 0;
    return @intCast(k);
}

pub fn DdeCmpStringHandles(h1: usize, h2: usize) callconv(cc) i32 {
    const x = stringOf(h1) orelse "";
    const y = stringOf(h2) orelse "";
    return switch (std.ascii.orderIgnoreCase(x, y)) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    };
}

pub fn DdeNameService(_: DWORD, _: usize, _: usize, _: UINT) callconv(cc) usize {
    return 1;
}

fn noConversation() usize {
    dde_error = DMLERR_NO_CONV_ESTABLISHED;
    return 0;
}

pub fn DdeConnectList(_: DWORD, _: usize, _: usize, _: usize, _: ?*const anyopaque) callconv(cc) usize {
    return noConversation();
}

pub fn DdeQueryNextServer(_: usize, _: usize) callconv(cc) usize {
    return 0;
}

pub fn DdeDisconnectList(_: usize) callconv(cc) BOOL {
    return 1;
}

pub fn DdeQueryConvInfo(_: usize, _: DWORD, _: ?*anyopaque) callconv(cc) UINT {
    return @intCast(noConversation());
}

pub fn DdeClientTransaction(_: ?*const u8, _: DWORD, _: usize, _: usize, _: UINT, _: UINT, _: DWORD, result: ?*DWORD) callconv(cc) usize {
    if (result) |r| r.* = 0;
    return noConversation();
}

pub fn DdeConnect(_: DWORD, _: usize, _: usize, _: ?*const anyopaque) callconv(cc) usize {
    return noConversation();
}

// No conversation is a good handle
pub fn DdeDisconnect(_: usize) callconv(cc) BOOL {
    return 0;
}

pub fn DdeSetUserHandle(_: usize, _: DWORD, _: usize) callconv(cc) BOOL {
    return 0;
}

pub fn DdeAbandonTransaction(_: DWORD, _: usize, _: DWORD) callconv(cc) BOOL {
    return 1;
}

pub fn DdePostAdvise(_: DWORD, _: usize, _: usize) callconv(cc) BOOL {
    return 1;
}

pub fn DdeEnableCallback(_: DWORD, _: usize, _: UINT) callconv(cc) BOOL {
    return 1;
}

// DATA HANDLES: a copy of the bytes (HDDEDATA: its address)
const Data = struct { tag: u32 = data_tag, bytes: []u8 };
const data_tag: u32 = 0x41544444; // "DDTA"

fn dataOf(h: usize) ?*Data {
    if (h == 0 or h % @alignOf(Data) != 0) return null;
    const d: *Data = @ptrFromInt(h);
    return if (d.tag == data_tag) d else null;
}

pub fn DdeCreateDataHandle(_: DWORD, src: ?[*]const u8, n: DWORD, off: DWORD, _: usize, _: UINT, _: UINT) callconv(cc) usize {
    const bytes = a.alloc(u8, n) catch return 0;
    if (src) |p| @memcpy(bytes, p[off..][0..n]) else @memset(bytes, 0);
    const d = a.create(Data) catch {
        a.free(bytes);
        return 0;
    };
    d.* = .{ .bytes = bytes };
    return @intFromPtr(d);
}

pub fn DdeAccessData(h: usize, size: ?*DWORD) callconv(cc) ?*u8 {
    const d = dataOf(h) orelse {
        if (size) |s| s.* = 0;
        dde_error = DMLERR_INVALIDPARAMETER;
        return null;
    };
    if (size) |s| s.* = @intCast(d.bytes.len);
    return if (d.bytes.len > 0) &d.bytes[0] else null;
}

pub fn DdeUnaccessData(h: usize) callconv(cc) BOOL {
    return @intFromBool(dataOf(h) != null);
}

// Its bytes from off into out (none: how many there are)
pub fn DdeGetData(h: usize, out: ?[*]u8, max: DWORD, off: DWORD) callconv(cc) DWORD {
    const d = dataOf(h) orelse return 0;
    if (off > d.bytes.len) return 0;
    const rest = d.bytes[off..];
    const o = out orelse return @intCast(rest.len);
    const k = @min(rest.len, max);
    @memcpy(o[0..k], rest[0..k]);
    return @intCast(k);
}

pub fn DdeFreeDataHandle(h: usize) callconv(cc) BOOL {
    const d = dataOf(h) orelse return 0;
    a.free(d.bytes);
    d.tag = 0;
    a.destroy(d);
    return 1;
}

// The DDE messages whose lParam packs two values (ACK, ADVISE, DATA,
// POKE) keep them in a pair here; the others carry one
const Pair = struct { lo: usize, hi: usize };
var pairs: std.ArrayListUnmanaged(?Pair) = .empty;
const pair_tag: usize = 0xDDE0_0000;

fn twoValues(msg: UINT) bool {
    return msg == 0x3E4 or msg == 0x3E2 or msg == 0x3E5 or msg == 0x3E7;
}

pub fn PackDDElParam(msg: UINT, lo: usize, hi: usize) callconv(cc) LPARAM {
    if (!twoValues(msg)) return @bitCast(hi);
    for (pairs.items, 0..) |*x, i| if (x.* == null) {
        x.* = .{ .lo = lo, .hi = hi };
        return @bitCast(pair_tag | (i + 1));
    };
    if (pairs.items.len >= 0xFFFF) return 0;
    pairs.append(a, .{ .lo = lo, .hi = hi }) catch return 0;
    return @bitCast(pair_tag | pairs.items.len);
}

pub fn ReuseDDElParam(lp: LPARAM, in: UINT, out: UINT, lo: usize, hi: usize) callconv(cc) LPARAM {
    _ = FreeDDElParam(in, lp);
    return PackDDElParam(out, lo, hi);
}

fn pairOf(lp: LPARAM) ?*?Pair {
    const v: usize = @bitCast(lp);
    const i = v & 0xFFFF;
    if (v & ~@as(usize, 0xFFFF) != pair_tag or i == 0 or i > pairs.items.len) return null;
    return &pairs.items[i - 1];
}

pub fn FreeDDElParam(msg: UINT, lp: LPARAM) callconv(cc) BOOL {
    if (!twoValues(msg)) return 1;
    const p = pairOf(lp) orelse return 0;
    p.* = null;
    return 1;
}

pub fn UnpackDDElParam(msg: UINT, lp: LPARAM, lo: ?*usize, hi: ?*usize) callconv(cc) BOOL {
    const v: usize = @bitCast(lp);
    var p: Pair = .{ .lo = 0, .hi = v };
    if (twoValues(msg)) {
        p = .{ .lo = v & 0xFFFF, .hi = v >> 16 };
        if (pairOf(lp)) |x| if (x.*) |got| {
            p = got;
        };
    }
    if (lo) |x| x.* = p.lo;
    if (hi) |x| x.* = p.hi;
    return 1;
}
