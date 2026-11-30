// CRYPT32 without certificates: text forms of binary data (Base64,
// with or without PEM headers, hex), CryptMem*, DPAPI. Protected
// data is AES-256-GCM under a key from the user's random 256-bit
// one (HKCU\Software\ZDOS\Protect, made on first use; the machine's
// in HKLM for CRYPTPROTECT_LOCAL_MACHINE), the blob's salt and the
// optional entropy (HMAC-SHA256). The description is kept in the
// blob, authenticated, not encrypted.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../advapi.zig");
const blocks = @import("netapi.zig");
const w = zdos.win32;
const cc = w.cc;
const a = zdos.allocator;
const Gcm = std.crypto.aead.aes_gcm.Aes256Gcm;
const HmacSha256 = std.crypto.auth.hmac.sha2.HmacSha256;

const ERROR_INVALID_DATA = 13;
const ERROR_NOT_ENOUGH_MEMORY = 8;
const ERROR_NOT_SUPPORTED = 50;
const ERROR_INVALID_PARAMETER = 87;
const ERROR_MORE_DATA = 234;

fn fail(e: u32) i32 {
    core.setLast(e);
    return 0;
}

// TEXT FORMS (CRYPT_STRING_*)

pub const Format = enum(u32) {
    base64header = 0,
    base64 = 1,
    binary = 2,
    base64request = 3,
    hex = 4,
    hexascii = 5,
    base64_any = 6,
    any = 7,
    hex_any = 8,
    base64crl = 9,
    hexaddr = 10,
    hexasciiaddr = 11,
    hexraw = 12,
    _,
};

const NOCRLF: u32 = 0x40000000;
const NOCR: u32 = 0x80000000;

fn pemLabel(f: Format) []const u8 {
    return switch (f) {
        .base64request => "NEW CERTIFICATE REQUEST",
        .base64crl => "X509 CRL",
        else => "CERTIFICATE",
    };
}

// Windows' text: Base64 in lines of 64, hex 16 bytes a line, each
// line ending CRLF (NOCR: LF, NOCRLF: nothing)
pub fn encode(data: []const u8, flags: u32, out: *std.ArrayListUnmanaged(u8)) !void {
    const f: Format = @enumFromInt(flags & 0xFFFF);
    const eol: []const u8 = if (flags & NOCRLF != 0) "" else if (flags & NOCR != 0) "\n" else "\r\n";
    const hex = "0123456789abcdef";
    switch (f) {
        .binary => try out.appendSlice(a, data),
        .base64, .base64header, .base64request, .base64crl => {
            const pem = f != .base64;
            if (pem) try out.writer(a).print("-----BEGIN {s}-----{s}", .{ pemLabel(f), eol });
            const E = std.base64.standard.Encoder;
            var i: usize = 0;
            while (i < data.len) : (i += 48) {
                const part = data[i..@min(i + 48, data.len)];
                const at = out.items.len;
                try out.resize(a, at + E.calcSize(part.len));
                _ = E.encode(out.items[at..], part);
                try out.appendSlice(a, eol);
            }
            if (pem) try out.writer(a).print("-----END {s}-----{s}", .{ pemLabel(f), eol });
        },
        .hex => for (data, 0..) |b, i| {
            try out.appendSlice(a, &.{ hex[b >> 4], hex[b & 15] });
            if (i + 1 == data.len or i % 16 == 15) {
                try out.appendSlice(a, eol);
            } else try out.appendSlice(a, if (i % 16 == 7) "  " else " ");
        },
        .hexraw => {
            for (data) |b| try out.appendSlice(a, &.{ hex[b >> 4], hex[b & 15] });
            try out.appendSlice(a, eol);
        },
        else => return error.NotSupported,
    }
}

pub const Decoded = struct { len: usize, skip: usize, format: Format };

fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\r' or c == '\n';
}

// Base64 with white space anywhere; out null: only the length
fn base64(text: []const u8, out: ?[]u8) !usize {
    var acc: u32 = 0;
    var bits: u5 = 0;
    var n: usize = 0;
    var pad: usize = 0;
    var digits: usize = 0;
    for (text) |c| {
        if (isSpace(c)) continue;
        if (c == '=') {
            pad += 1;
            continue;
        }
        if (pad > 0) return error.Invalid;
        const v: u32 = switch (c) {
            'A'...'Z' => c - 'A',
            'a'...'z' => c - 'a' + 26,
            '0'...'9' => c - '0' + 52,
            '+', '-' => 62,
            '/', '_' => 63,
            else => return error.Invalid,
        };
        digits += 1;
        acc = acc << 6 | v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            if (out) |o| {
                if (n >= o.len) return error.MoreData;
                o[n] = @truncate(acc >> bits);
            }
            n += 1;
        }
    }
    if (pad > 2 or digits % 4 == 1) return error.Invalid;
    if (pad > 0 and (digits + pad) % 4 != 0) return error.Invalid;
    return n;
}

// "-----BEGIN X-----" ... "-----END X-----": the Base64 between and
// where it starts
fn pemBody(text: []const u8) ?struct { body: []const u8, skip: usize } {
    const begin = std.mem.indexOf(u8, text, "-----BEGIN ") orelse return null;
    const close = std.mem.indexOfPos(u8, text, begin + 11, "-----") orelse return null;
    var start = close + 5;
    while (start < text.len and (text[start] == '\r' or text[start] == '\n')) start += 1;
    const end = std.mem.indexOfPos(u8, text, start, "-----END ") orelse return null;
    return .{ .body = text[start..end], .skip = begin };
}

fn hexDigit(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

// Pairs of digits, white space between pairs (raw: none)
fn hexText(text: []const u8, raw: bool, out: ?[]u8) !usize {
    var n: usize = 0;
    var i: usize = 0;
    while (i < text.len) {
        if (isSpace(text[i])) {
            if (raw and text[i] != '\r' and text[i] != '\n') return error.Invalid;
            i += 1;
            continue;
        }
        if (i + 1 >= text.len) return error.Invalid;
        const hi = hexDigit(text[i]) orelse return error.Invalid;
        const lo = hexDigit(text[i + 1]) orelse return error.Invalid;
        if (out) |o| {
            if (n >= o.len) return error.MoreData;
            o[n] = hi << 4 | lo;
        }
        n += 1;
        i += 2;
    }
    return n;
}

pub fn decode(text: []const u8, flags: u32, out: ?[]u8) !Decoded {
    const f: Format = @enumFromInt(flags & 0xFFFF);
    switch (f) {
        .base64 => return .{ .len = try base64(text, out), .skip = 0, .format = .base64 },
        .base64header, .base64request, .base64crl => {
            const p = pemBody(text) orelse return error.Invalid;
            return .{ .len = try base64(p.body, out), .skip = p.skip, .format = f };
        },
        .binary => {
            if (out) |o| {
                if (o.len < text.len) return error.MoreData;
                @memcpy(o[0..text.len], text);
            }
            return .{ .len = text.len, .skip = 0, .format = .binary };
        },
        .hex => return .{ .len = try hexText(text, false, out), .skip = 0, .format = .hex },
        .hexraw => return .{ .len = try hexText(text, true, out), .skip = 0, .format = .hexraw },
        .hex_any => {
            if (hexText(text, true, out)) |n| return .{ .len = n, .skip = 0, .format = .hexraw } else |e| if (e == error.MoreData) return e;
            return .{ .len = try hexText(text, false, out), .skip = 0, .format = .hex };
        },
        .base64_any, .any => {
            if (decode(text, @intFromEnum(Format.base64header), out)) |d| return d else |e| if (e == error.MoreData) return e;
            if (decode(text, @intFromEnum(Format.base64), out)) |d| return d else |e| if (e == error.MoreData or f == .base64_any) return e;
            return decode(text, @intFromEnum(Format.binary), out);
        },
        else => return error.NotSupported,
    }
}

fn encodeErr(e: anyerror) i32 {
    return fail(switch (e) {
        error.NotSupported => ERROR_INVALID_PARAMETER,
        else => ERROR_NOT_ENOUGH_MEMORY,
    });
}

// Out null: the size with the 0; else the characters without it
fn binaryToString(comptime C: type, data: ?[*]const u8, n: u32, flags: u32, out: ?[*]C, size: ?*u32) i32 {
    const l = size orelse return fail(ERROR_INVALID_PARAMETER);
    const d = if (data) |p| p[0..n] else if (n == 0) &[_]u8{} else return fail(ERROR_INVALID_PARAMETER);
    var text: std.ArrayListUnmanaged(u8) = .empty;
    defer text.deinit(a);
    encode(d, flags, &text) catch |e| return encodeErr(e);
    const binary = flags & 0xFFFF == @intFromEnum(Format.binary);
    const len = text.items.len;
    // the binary form: bytes, no 0:
    const need: u32 = @intCast(if (binary) (if (C == u16) (len + 1) / 2 else len) else len + 1);
    const o = out orelse {
        l.* = need;
        return 1;
    };
    if (l.* < need) {
        l.* = need;
        return fail(ERROR_MORE_DATA);
    }
    if (binary) {
        @memcpy(@as([*]u8, @ptrCast(o))[0..len], text.items);
        l.* = need;
        return 1;
    }
    for (text.items, 0..) |c, i| o[i] = c;
    o[len] = 0;
    l.* = @intCast(len);
    return 1;
}

pub fn CryptBinaryToStringA(data: ?[*]const u8, n: u32, flags: u32, out: ?[*]u8, size: ?*u32) callconv(cc) i32 {
    return binaryToString(u8, data, n, flags, out, size);
}

pub fn CryptBinaryToStringW(data: ?[*]const u8, n: u32, flags: u32, out: ?[*]u16, size: ?*u32) callconv(cc) i32 {
    return binaryToString(u16, data, n, flags, out, size);
}

fn stringToBinary(text: []const u8, flags: u32, out: ?[*]u8, size: ?*u32, skip: ?*u32, used: ?*u32) i32 {
    const l = size orelse return fail(ERROR_INVALID_PARAMETER);
    const d = decode(text, flags, if (out) |o| o[0..l.*] else null) catch |e| {
        if (e == error.MoreData) {
            if (decode(text, flags, null)) |x| l.* = @intCast(x.len) else |_| {}
        }
        return fail(switch (e) {
            error.MoreData => ERROR_MORE_DATA,
            error.NotSupported => ERROR_INVALID_PARAMETER,
            else => ERROR_INVALID_DATA,
        });
    };
    l.* = @intCast(d.len);
    if (skip) |p| p.* = @intCast(d.skip);
    if (used) |p| p.* = @intFromEnum(d.format);
    return 1;
}

// Length 0: up to the 0
pub fn CryptStringToBinaryA(text: ?[*]const u8, n: u32, flags: u32, out: ?[*]u8, size: ?*u32, skip: ?*u32, used: ?*u32) callconv(cc) i32 {
    const t = text orelse return fail(ERROR_INVALID_PARAMETER);
    const s = if (n == 0) std.mem.span(@as([*:0]const u8, @ptrCast(t))) else t[0..n];
    return stringToBinary(s, flags, out, size, skip, used);
}

pub fn CryptStringToBinaryW(text: ?[*]const u16, n: u32, flags: u32, out: ?[*]u8, size: ?*u32, skip: ?*u32, used: ?*u32) callconv(cc) i32 {
    const t = text orelse return fail(ERROR_INVALID_PARAMETER);
    const units = if (n == 0) w.wideLen(t) else n;
    // Base64 and hex are ASCII; another unit can't be valid:
    const s = a.alloc(u8, units) catch return fail(ERROR_NOT_ENOUGH_MEMORY);
    defer a.free(s);
    for (t[0..units], 0..) |c, i| s[i] = if (c < 0x80) @intCast(c) else 0xFF;
    return stringToBinary(s, flags, out, size, skip, used);
}

// MEMORY

pub fn CryptMemAlloc(n: u32) callconv(cc) ?*anyopaque {
    return blocks.alloc(n);
}

pub fn CryptMemFree(p: ?*anyopaque) callconv(cc) void {
    blocks.free(p);
}

pub fn CryptMemRealloc(p: ?*anyopaque, n: u32) callconv(cc) ?*anyopaque {
    const old = p orelse return blocks.alloc(n);
    const m = blocks.alloc(n) orelse return null;
    const keep = @min(blocks.sizeOf(old), n);
    @memcpy(m[0..keep], @as([*]const u8, @ptrCast(old))[0..keep]);
    blocks.free(old);
    return m;
}

// DPAPI'S BLOB: "ZDPA", version 1, flags (1: the machine's key),
// two reserved bytes; salt 16, nonce 12, the description's length
// (bytes, UTF-16) and the description; the data encrypted; the tag.
// All but the data and the tag is the cipher's associated data.

const magic = "ZDPA";
const salt_len = 16;
const nonce_len = Gcm.nonce_length;
const tag_len = Gcm.tag_length;
const head_len = 8 + salt_len + nonce_len + 4;

pub fn sealedLen(desc_bytes: usize, data_len: usize) usize {
    return head_len + desc_bytes + data_len + tag_len;
}

fn blobKey(master: [32]u8, salt: []const u8, entropy: []const u8) [32]u8 {
    var h = HmacSha256.init(&master);
    h.update("ZDOS DPAPI");
    h.update(salt);
    h.update(entropy);
    var k: [32]u8 = undefined;
    h.final(&k);
    return k;
}

// out: sealedLen bytes; fresh: the salt and the nonce, random
pub fn seal(master: [32]u8, machine: bool, desc: []const u8, entropy: []const u8, data: []const u8, fresh: [salt_len + nonce_len]u8, out: []u8) void {
    @memcpy(out[0..4], magic);
    out[4] = 1;
    out[5] = @intFromBool(machine);
    out[6] = 0;
    out[7] = 0;
    out[8..][0 .. salt_len + nonce_len].* = fresh;
    std.mem.writeInt(u32, out[head_len - 4 ..][0..4], @intCast(desc.len), .little);
    @memcpy(out[head_len..][0..desc.len], desc);
    const ad_len = head_len + desc.len;
    var key = blobKey(master, out[8..][0..salt_len], entropy);
    defer std.crypto.secureZero(u8, &key);
    const nonce = out[8 + salt_len ..][0..nonce_len].*;
    Gcm.encrypt(out[ad_len..][0..data.len], out[ad_len + data.len ..][0..tag_len], data, out[0..ad_len], nonce, key);
}

pub const Opened = struct { desc: []const u8, data_len: usize, machine: bool };

pub fn blobMachine(blob: []const u8) ?bool {
    if (blob.len < head_len + tag_len or !std.mem.eql(u8, blob[0..4], magic) or blob[4] != 1) return null;
    return blob[5] & 1 != 0;
}

// The data into out (blob.len - sealedLen(desc, 0) bytes at least)
pub fn open(master: [32]u8, blob: []const u8, entropy: []const u8, out: []u8) !Opened {
    const machine = blobMachine(blob) orelse return error.Invalid;
    const desc_len = std.mem.readInt(u32, blob[head_len - 4 ..][0..4], .little);
    if (desc_len > blob.len - head_len - tag_len) return error.Invalid;
    const ad_len = head_len + desc_len;
    const data_len = blob.len - ad_len - tag_len;
    if (out.len < data_len) return error.Invalid;
    var key = blobKey(master, blob[8..][0..salt_len], entropy);
    defer std.crypto.secureZero(u8, &key);
    const nonce = blob[8 + salt_len ..][0..nonce_len].*;
    const tag = blob[ad_len + data_len ..][0..tag_len].*;
    Gcm.decrypt(out[0..data_len], blob[ad_len..][0..data_len], tag, blob[0..ad_len], nonce, key) catch return error.Invalid;
    return .{ .desc = blob[head_len..][0..desc_len], .data_len = data_len, .machine = machine };
}

// THE KEYS: the user's (HKCU) or the machine's (HKLM), made when
// asked to

const HKCU: usize = 0x80000001;
const HKLM: usize = 0x80000002;
const REG_BINARY = 3;

fn wide(comptime s: []const u8) [*:0]const u16 {
    return std.unicode.utf8ToUtf16LeStringLiteral(s);
}

fn masterKey(machine: bool, make: bool) ?[32]u8 {
    var k: usize = 0;
    const root = if (machine) HKLM else HKCU;
    const path = wide("Software\\ZDOS\\Protect");
    const st = if (make) core.RegCreateKeyExW(root, path, 0, null, 0, 0, null, &k, null) else core.RegOpenKeyExW(root, path, 0, 0, &k);
    if (st != 0) {
        core.setLast(@intCast(st));
        return null;
    }
    defer _ = core.RegCloseKey(k);
    var key: [32]u8 = undefined;
    var size: u32 = key.len;
    var kind: u32 = 0;
    if (core.RegQueryValueExW(k, wide("Key"), null, &kind, &key, &size) == 0 and kind == REG_BINARY and size == key.len) return key;
    if (!make) {
        core.setLast(ERROR_INVALID_DATA);
        return null;
    }
    zdos.randomBytes(&key);
    const set = core.RegSetValueExW(k, wide("Key"), 0, REG_BINARY, &key, key.len);
    if (set != 0) {
        core.setLast(@intCast(set));
        return null;
    }
    return key;
}

const DATA_BLOB = zdos.advapi_api.DATA_BLOB;
const CRYPTPROTECT_LOCAL_MACHINE = 0x4;

fn bytesOf(b: ?*const DATA_BLOB) []const u8 {
    const x = b orelse return &.{};
    const p = x.pbData orelse return &.{};
    return p[0..x.cbData];
}

pub fn CryptProtectData(in: ?*const DATA_BLOB, desc: ?[*:0]const u16, entropy: ?*const DATA_BLOB, _: ?*anyopaque, _: ?*anyopaque, flags: u32, out: ?*DATA_BLOB) callconv(cc) i32 {
    const o = out orelse return fail(ERROR_INVALID_PARAMETER);
    if (in == null) return fail(ERROR_INVALID_PARAMETER);
    const data = bytesOf(in);
    const machine = flags & CRYPTPROTECT_LOCAL_MACHINE != 0;
    var master = masterKey(machine, true) orelse return 0;
    defer std.crypto.secureZero(u8, &master);
    const d: []const u8 = if (desc) |p| @as([*]const u8, @ptrCast(p))[0 .. w.wideLen(p) * 2] else &.{};
    const n = sealedLen(d.len, data.len);
    const k = core.kernelTable() orelse return fail(ERROR_NOT_ENOUGH_MEMORY);
    const m = k.LocalAlloc(0, n);
    if (m == 0) return fail(ERROR_NOT_ENOUGH_MEMORY);
    const p: [*]u8 = @ptrFromInt(m);
    var fresh: [salt_len + nonce_len]u8 = undefined;
    zdos.randomBytes(&fresh);
    seal(master, machine, d, bytesOf(entropy), data, fresh, p[0..n]);
    o.* = .{ .cbData = @intCast(n), .pbData = p };
    return 1;
}

// Another key, other entropy or a changed blob: ERROR_INVALID_DATA
pub fn CryptUnprotectData(in: ?*const DATA_BLOB, desc: ?*?[*:0]u16, entropy: ?*const DATA_BLOB, _: ?*anyopaque, _: ?*anyopaque, _: u32, out: ?*DATA_BLOB) callconv(cc) i32 {
    const o = out orelse return fail(ERROR_INVALID_PARAMETER);
    const blob = bytesOf(in);
    const machine = blobMachine(blob) orelse return fail(ERROR_INVALID_DATA);
    var master = masterKey(machine, false) orelse return 0;
    defer std.crypto.secureZero(u8, &master);
    const k = core.kernelTable() orelse return fail(ERROR_NOT_ENOUGH_MEMORY);
    const m = k.LocalAlloc(0, @max(blob.len, 1));
    if (m == 0) return fail(ERROR_NOT_ENOUGH_MEMORY);
    const p: [*]u8 = @ptrFromInt(m);
    const got = open(master, blob, bytesOf(entropy), p[0..blob.len]) catch {
        _ = k.LocalFree(m);
        return fail(ERROR_INVALID_DATA);
    };
    if (desc) |dp| {
        // LPTR: zeroed, the 0 after the text:
        const t = k.LocalAlloc(0x40, got.desc.len + 2);
        if (t == 0) {
            _ = k.LocalFree(m);
            return fail(ERROR_NOT_ENOUGH_MEMORY);
        }
        @memcpy(@as([*]u8, @ptrFromInt(t))[0..got.desc.len], got.desc);
        dp.* = @ptrFromInt(t);
    }
    o.* = .{ .cbData = @intCast(got.data_len), .pbData = p };
    return 1;
}

// PROTECTED MEMORY: in place, blocks of 16; AES-256-CBC (no IV)
// under a key of the program's (SAME_PROCESS) or the user's DPAPI key

const block_size = 16;
const CRYPTPROTECTMEMORY_CROSS_PROCESS = 1;
const CRYPTPROTECTMEMORY_SAME_LOGON = 2;
const Aes = std.crypto.core.aes.Aes256;

var process_key: ?[32]u8 = null;

fn memoryKey(flags: u32) ?[32]u8 {
    if (flags == CRYPTPROTECTMEMORY_CROSS_PROCESS or flags == CRYPTPROTECTMEMORY_SAME_LOGON) {
        const m = masterKey(false, true) orelse return null;
        return blobKey(m, "memory", &.{});
    }
    if (process_key == null) {
        var k: [32]u8 = undefined;
        zdos.randomBytes(&k);
        process_key = k;
    }
    return process_key.?;
}

fn protectMemory(p: ?*anyopaque, n: u32, flags: u32, enc: bool) i32 {
    if (flags > 2) return fail(ERROR_INVALID_PARAMETER);
    if (n % block_size != 0) return fail(ERROR_INVALID_PARAMETER);
    const d: [*]u8 = @ptrCast(p orelse return fail(ERROR_INVALID_PARAMETER));
    var key = memoryKey(flags) orelse return 0;
    defer std.crypto.secureZero(u8, &key);
    var chain: [16]u8 = @splat(0);
    var i: usize = 0;
    if (enc) {
        const c = Aes.initEnc(key);
        while (i < n) : (i += block_size) {
            const b = d[i..][0..16];
            for (b, chain) |*x, y| x.* ^= y;
            c.encrypt(b, b);
            chain = b.*;
        }
    } else {
        const c = Aes.initDec(key);
        while (i < n) : (i += block_size) {
            const b = d[i..][0..16];
            const next = b.*;
            c.decrypt(b, b);
            for (b, chain) |*x, y| x.* ^= y;
            chain = next;
        }
    }
    return 1;
}

pub fn CryptProtectMemory(p: ?*anyopaque, n: u32, flags: u32) callconv(cc) i32 {
    return protectMemory(p, n, flags, true);
}

pub fn CryptUnprotectMemory(p: ?*anyopaque, n: u32, flags: u32) callconv(cc) i32 {
    return protectMemory(p, n, flags, false);
}
