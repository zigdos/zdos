// CRYPTOAPI'S KEYS: AES (128, 256 bits; CBC or ECB, PKCS #5
// padding) and RC4 made, derived from a hash, imported and
// exported as PLAINTEXTKEYBLOBs; an RC2 blob only as an HMAC's key.
// No RSA: no key pairs, signatures NTE_NO_KEY. The provider is
// "Microsoft Enhanced RSA and AES Cryptographic Provider", listing
// only what is here.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../advapi.zig");
const hashes = @import("hashes.zig");
const cc = zdos.win32.cc;
const a = zdos.allocator;
const aes = std.crypto.core.aes;

const NTE_BAD_KEY: u32 = 0x80090003;
const NTE_BAD_LEN: u32 = 0x80090004;
const NTE_BAD_DATA: u32 = 0x80090005;
const NTE_BAD_HASH: u32 = 0x80090002;
const NTE_BAD_ALGID: u32 = 0x80090008;
const NTE_BAD_TYPE: u32 = 0x8009000A;
const NTE_NO_KEY: u32 = 0x8009000D;
const E_MORE_DATA: u32 = 234;
const E_NO_MORE_ITEMS: u32 = 259;
const E_INVALID_PARAMETER: u32 = 87;

const CALG_RC2: u32 = 0x6602;
const CALG_RC4: u32 = 0x6801;
const CALG_AES_128: u32 = 0x660E;
const CALG_AES_192: u32 = 0x660F;
const CALG_AES_256: u32 = 0x6610;
const CALG_AES: u32 = 0x6611;
const CRYPT_MODE_CBC: u32 = 1;
const CRYPT_MODE_ECB: u32 = 2;
const PLAINTEXTKEYBLOB: u8 = 8;
const KP_IV = 1;
const KP_SALT = 2;
const KP_PADDING = 3;
const KP_MODE = 4;
const KP_PERMISSIONS = 6;
const KP_ALGID = 7;
const KP_BLOCKLEN = 8;
const KP_KEYLEN = 9;
const KP_EFFECTIVE_KEYLEN = 19;

fn fail(e: u32) i32 {
    core.setLast(e);
    return 0;
}

const key_tag: u32 = 0x59454B43; // "CKEY"

const Key = struct {
    tag: u32 = key_tag,
    alg: u32,
    bytes: [128]u8 = undefined,
    len: usize,
    mode: u32 = CRYPT_MODE_CBC,
    iv: [16]u8 = @splat(0),
    iv0: [16]u8 = @splat(0), // the set one, again after a final block
    rc4: [256]u8 = undefined,
    ri: u8 = 0,
    rj: u8 = 0,

    fn isAes(k: *const Key) bool {
        return k.alg == CALG_AES_128 or k.alg == CALG_AES_256;
    }

    fn reset(k: *Key) void {
        k.iv = k.iv0;
        if (k.alg != CALG_RC4) return;
        for (&k.rc4, 0..) |*s, i| s.* = @intCast(i);
        var j: u8 = 0;
        for (0..256) |i| {
            j +%= k.rc4[i] +% k.bytes[i % k.len];
            std.mem.swap(u8, &k.rc4[i], &k.rc4[j]);
        }
        k.ri = 0;
        k.rj = 0;
    }

    fn stream(k: *Key, data: []u8) void {
        for (data) |*b| {
            k.ri +%= 1;
            k.rj +%= k.rc4[k.ri];
            std.mem.swap(u8, &k.rc4[k.ri], &k.rc4[k.rj]);
            b.* ^= k.rc4[k.rc4[k.ri] +% k.rc4[k.rj]];
        }
    }

    fn block(k: *Key, out: *[16]u8, in: *const [16]u8, enc: bool) void {
        if (k.len == 16) {
            const key = k.bytes[0..16].*;
            if (enc) aes.Aes128.initEnc(key).encrypt(out, in) else aes.Aes128.initDec(key).decrypt(out, in);
        } else {
            const key = k.bytes[0..32].*;
            if (enc) aes.Aes256.initEnc(key).encrypt(out, in) else aes.Aes256.initDec(key).decrypt(out, in);
        }
    }
};

fn keyOf(h: usize) ?*Key {
    if (h == 0) return null;
    const k: *Key = @ptrFromInt(h);
    return if (k.tag == key_tag) k else null;
}

// For hashes.zig: an HMAC's key
pub fn keyBytes(h: usize) ?[]const u8 {
    const k = keyOf(h) orelse return null;
    return k.bytes[0..k.len];
}

// The key's bytes for alg (0: the default length)
fn lenFor(alg: u32, bits: u32) ?usize {
    return switch (alg) {
        CALG_AES_128 => if (bits == 0 or bits == 128) 16 else null,
        CALG_AES_256 => if (bits == 0 or bits == 256) 32 else null,
        CALG_RC4 => if (bits == 0) 16 else if (bits >= 40 and bits <= 2048 and bits % 8 == 0) bits / 8 else null,
        else => null,
    };
}

fn newKey(alg: u32, bytes: []const u8, out: *usize) i32 {
    if (bytes.len == 0 or bytes.len > 128) return fail(NTE_BAD_LEN);
    const k = a.create(Key) catch return fail(8);
    k.* = .{ .alg = alg, .len = bytes.len };
    @memcpy(k.bytes[0..bytes.len], bytes);
    k.reset();
    out.* = @intFromPtr(k);
    return 1;
}

// AT_KEYEXCHANGE, AT_SIGNATURE and RSA: no key pairs here
pub fn CryptGenKey(_: usize, alg: u32, flags: u32, out: ?*usize) callconv(cc) i32 {
    const o = out orelse return fail(E_INVALID_PARAMETER);
    const n = lenFor(alg, flags >> 16) orelse return fail(if (alg == CALG_AES_192 or alg == CALG_AES) NTE_BAD_ALGID else if (lenFor(alg, 0) != null) NTE_BAD_FLAGS else NTE_BAD_ALGID);
    var b: [256]u8 = undefined;
    _ = core.SystemFunction036(&b, @intCast(n));
    defer std.crypto.secureZero(u8, &b);
    return newKey(alg, b[0..n], o);
}

const NTE_BAD_FLAGS: u32 = 0x80090009;

// As Microsoft documents it: the hash's first bytes, or, when the
// hash is too short or not SHA-2 for an AES key, the hash run over
// 64 bytes of 0x36, then of 0x5C, each XORed with the value
pub fn CryptDeriveKey(_: usize, alg: u32, hh: usize, flags: u32, out: ?*usize) callconv(cc) i32 {
    const o = out orelse return fail(E_INVALID_PARAMETER);
    const h = hashes.hashOf(hh) orelse return fail(NTE_BAD_HASH);
    if (h.waiting) return fail(NTE_BAD_HASH);
    const n = lenFor(alg, flags >> 16) orelse return fail(NTE_BAD_ALGID);
    const v = h.finish();
    const sha2 = h.algo == .sha256 or h.algo == .sha384 or h.algo == .sha512;
    var key: [128]u8 = undefined;
    defer std.crypto.secureZero(u8, &key);
    if (n <= v.len and (sha2 or alg == CALG_RC4)) {
        @memcpy(key[0..n], v[0..n]);
    } else {
        const dl = hashes.digestLen(h.algo);
        var got: usize = 0;
        for ([2]u8{ 0x36, 0x5C }) |pad| {
            var buf: [64]u8 = @splat(pad);
            for (v[0..@min(v.len, 64)], 0..) |c, i| buf[i] ^= c;
            const x = hashes.Hash.make(h.algo, null) orelse return fail(8);
            defer _ = hashes.CryptDestroyHash(@intFromPtr(x));
            x.ctx.update(&buf);
            const d = x.finish();
            const take = @min(dl, key.len - got);
            @memcpy(key[got .. got + take], d[0..take]);
            got += take;
        }
        if (n > got) return fail(NTE_BAD_LEN);
    }
    return newKey(alg, key[0..n], o);
}

pub fn CryptDestroyKey(h: usize) callconv(cc) i32 {
    const k = keyOf(h) orelse return fail(NTE_BAD_KEY);
    std.crypto.secureZero(u8, &k.bytes);
    std.crypto.secureZero(u8, &k.rc4);
    k.tag = 0;
    a.destroy(k);
    return 1;
}

pub fn CryptDuplicateKey(h: usize, _: ?*u32, _: u32, out: ?*usize) callconv(cc) i32 {
    const k = keyOf(h) orelse return fail(NTE_BAD_KEY);
    const o = out orelse return fail(E_INVALID_PARAMETER);
    const y = a.create(Key) catch return fail(8);
    y.* = k.*;
    o.* = @intFromPtr(y);
    return 1;
}

// ENCRYPTING in place: whole blocks until the final call, which pads
fn hashData(hh: usize, data: []const u8) i32 {
    if (hh == 0) return 1;
    return hashes.CryptHashData(hh, data.ptr, @intCast(data.len), 0);
}

pub fn CryptEncrypt(h: usize, hh: usize, final: i32, _: u32, data: ?[*]u8, len: ?*u32, cap: u32) callconv(cc) i32 {
    const k = keyOf(h) orelse return fail(NTE_BAD_KEY);
    const l = len orelse return fail(E_INVALID_PARAMETER);
    const n: usize = l.*;
    if (k.alg == CALG_RC4) {
        const d = data orelse return 1;
        if (hashData(hh, d[0..n]) == 0) return 0;
        k.stream(d[0..n]);
        if (final != 0) k.reset();
        return 1;
    }
    if (!k.isAes()) return fail(NTE_BAD_ALGID);
    if (final == 0 and n % 16 != 0) return fail(NTE_BAD_DATA);
    const total = if (final != 0) n + 16 - n % 16 else n;
    const d = data orelse {
        l.* = @intCast(total);
        return 1;
    };
    if (cap < total) {
        l.* = @intCast(total);
        return fail(E_MORE_DATA);
    }
    if (hashData(hh, d[0..n]) == 0) return 0;
    if (total > n) @memset(d[n..total], @intCast(total - n));
    var i: usize = 0;
    while (i < total) : (i += 16) {
        var in: [16]u8 = d[i..][0..16].*;
        if (k.mode == CRYPT_MODE_CBC) {
            for (&in, k.iv) |*x, y| x.* ^= y;
        }
        k.block(d[i..][0..16], &in, true);
        if (k.mode == CRYPT_MODE_CBC) k.iv = d[i..][0..16].*;
    }
    l.* = @intCast(total);
    if (final != 0) k.reset();
    return 1;
}

pub fn CryptDecrypt(h: usize, hh: usize, final: i32, _: u32, data: ?[*]u8, len: ?*u32) callconv(cc) i32 {
    const k = keyOf(h) orelse return fail(NTE_BAD_KEY);
    const l = len orelse return fail(E_INVALID_PARAMETER);
    const n: usize = l.*;
    const d = data orelse return fail(E_INVALID_PARAMETER);
    if (k.alg == CALG_RC4) {
        k.stream(d[0..n]);
        if (final != 0) k.reset();
        return hashData(hh, d[0..n]);
    }
    if (!k.isAes()) return fail(NTE_BAD_ALGID);
    if (n % 16 != 0 or (final != 0 and n == 0)) return fail(NTE_BAD_DATA);
    var i: usize = 0;
    while (i < n) : (i += 16) {
        const in: [16]u8 = d[i..][0..16].*;
        k.block(d[i..][0..16], &in, false);
        if (k.mode == CRYPT_MODE_CBC) {
            for (d[i..][0..16], k.iv) |*x, y| x.* ^= y;
            k.iv = in;
        }
    }
    var m = n;
    if (final != 0) {
        k.reset();
        const p = d[n - 1];
        if (p == 0 or p > 16) return fail(NTE_BAD_DATA);
        for (d[n - p .. n]) |c| if (c != p) return fail(NTE_BAD_DATA);
        m = n - p;
    }
    l.* = @intCast(m);
    return hashData(hh, d[0..m]);
}

// BLOBS: BLOBHEADER (type, version, reserved, the algorithm), the
// key's size, its bytes

pub fn CryptImportKey(_: usize, blob: ?[*]const u8, len: u32, _: usize, _: u32, out: ?*usize) callconv(cc) i32 {
    const b = blob orelse return fail(E_INVALID_PARAMETER);
    const o = out orelse return fail(E_INVALID_PARAMETER);
    if (len < 12) return fail(NTE_BAD_DATA);
    if (b[0] != PLAINTEXTKEYBLOB) return fail(NTE_BAD_TYPE);
    const alg = std.mem.readInt(u32, b[4..8], .little);
    const n = std.mem.readInt(u32, b[8..12], .little);
    if (n > len - 12) return fail(NTE_BAD_DATA);
    switch (alg) {
        CALG_AES_128, CALG_AES_256 => if (lenFor(alg, n * 8) == null) return fail(NTE_BAD_DATA),
        CALG_RC4, CALG_RC2 => {}, // RC2: an HMAC's key only
        else => return fail(NTE_BAD_ALGID),
    }
    return newKey(alg, b[12 .. 12 + n], o);
}

pub fn CryptExportKey(h: usize, _: usize, kind: u32, _: u32, out: ?[*]u8, len: ?*u32) callconv(cc) i32 {
    const k = keyOf(h) orelse return fail(NTE_BAD_KEY);
    const l = len orelse return fail(E_INVALID_PARAMETER);
    if (kind != PLAINTEXTKEYBLOB) return fail(NTE_BAD_TYPE);
    const need: u32 = @intCast(12 + k.len);
    const o = out orelse {
        l.* = need;
        return 1;
    };
    if (l.* < need) {
        l.* = need;
        return fail(E_MORE_DATA);
    }
    o[0] = PLAINTEXTKEYBLOB;
    o[1] = 2; // CUR_BLOB_VERSION
    o[2] = 0;
    o[3] = 0;
    std.mem.writeInt(u32, o[4..8], k.alg, .little);
    std.mem.writeInt(u32, o[8..12], @intCast(k.len), .little);
    @memcpy(o[12 .. 12 + k.len], k.bytes[0..k.len]);
    l.* = need;
    return 1;
}

// KEY PARAMETERS: the IV, mode and padding (PKCS5_PADDING only) set;
// the algorithm, lengths and permissions read too

pub fn CryptSetKeyParam(h: usize, param: u32, data: ?[*]const u8, _: u32) callconv(cc) i32 {
    const k = keyOf(h) orelse return fail(NTE_BAD_KEY);
    const d = data orelse return fail(E_INVALID_PARAMETER);
    switch (param) {
        KP_IV => {
            if (!k.isAes()) return 1;
            k.iv0 = d[0..16].*;
            k.iv = k.iv0;
        },
        KP_MODE => {
            const m = std.mem.readInt(u32, d[0..4], .little);
            if (m != CRYPT_MODE_CBC and m != CRYPT_MODE_ECB) return fail(NTE_BAD_DATA);
            k.mode = m;
        },
        KP_PADDING => if (std.mem.readInt(u32, d[0..4], .little) != 1) return fail(NTE_BAD_DATA),
        KP_SALT, KP_EFFECTIVE_KEYLEN, KP_PERMISSIONS => {},
        else => return fail(NTE_BAD_TYPE),
    }
    return 1;
}

pub fn CryptGetKeyParam(h: usize, param: u32, out: ?[*]u8, len: ?*u32, _: u32) callconv(cc) i32 {
    const k = keyOf(h) orelse return fail(NTE_BAD_KEY);
    const l = len orelse return fail(E_INVALID_PARAMETER);
    var four: [4]u8 = undefined;
    const value: []const u8 = switch (param) {
        KP_IV => k.iv[0..if (k.isAes()) 16 else 0],
        else => blk: {
            const v: u32 = switch (param) {
                KP_ALGID => k.alg,
                KP_KEYLEN => @intCast(k.len * 8),
                KP_BLOCKLEN => if (k.isAes()) 128 else 0,
                KP_MODE => k.mode,
                KP_PADDING => 1,
                KP_PERMISSIONS => 0x3F,
                else => return fail(NTE_BAD_TYPE),
            };
            std.mem.writeInt(u32, &four, v, .little);
            break :blk &four;
        },
    };
    const o = out orelse {
        l.* = @intCast(value.len);
        return 1;
    };
    if (l.* < value.len) {
        l.* = @intCast(value.len);
        return fail(E_MORE_DATA);
    }
    @memcpy(o[0..value.len], value);
    l.* = @intCast(value.len);
    return 1;
}

// HASH PARAMETERS: HP_HMAC_INFO (5) names an HMAC's hash (its own
// pads ignored), HP_HASHVAL (2) sets the value

pub fn CryptSetHashParam(hh: usize, param: u32, data: ?[*]const u8, _: u32) callconv(cc) i32 {
    const x = hashes.hashOf(hh) orelse return fail(NTE_BAD_HASH);
    const d = data orelse return fail(E_INVALID_PARAMETER);
    switch (param) {
        5 => {
            if (!x.waiting) return fail(NTE_BAD_TYPE);
            const al = hashes.calg(std.mem.readInt(u32, d[0..4], .little)) orelse return fail(NTE_BAD_ALGID);
            var key: [128]u8 = undefined;
            defer std.crypto.secureZero(u8, &key);
            const n = x.hmac_key_len;
            @memcpy(key[0..n], x.hmac_key[0..n]);
            x.setup(al, key[0..n]);
        },
        2 => {
            if (x.waiting) return fail(NTE_BAD_HASH);
            const n = hashes.digestLen(x.algo);
            @memcpy(x.digest[0..n], d[0..n]);
            x.done = true;
        },
        else => return fail(NTE_BAD_TYPE),
    }
    return 1;
}

// SIGNATURES: no private keys (NTE_NO_KEY), no public ones to check with

pub fn CryptGetUserKey(_: usize, _: u32, _: ?*usize) callconv(cc) i32 {
    return fail(NTE_NO_KEY);
}

pub fn CryptSignHashW(_: usize, _: u32, _: ?[*:0]const u16, _: u32, _: ?[*]u8, _: ?*u32) callconv(cc) i32 {
    return fail(NTE_NO_KEY);
}

pub fn CryptSignHashA(_: usize, _: u32, _: ?[*:0]const u8, _: u32, _: ?[*]u8, _: ?*u32) callconv(cc) i32 {
    return fail(NTE_NO_KEY);
}

pub fn CryptVerifySignatureW(_: usize, _: ?[*]const u8, _: u32, _: usize, _: ?[*:0]const u16, _: u32) callconv(cc) i32 {
    return fail(NTE_BAD_KEY);
}

pub fn CryptVerifySignatureA(_: usize, _: ?[*]const u8, _: u32, _: usize, _: ?[*:0]const u8, _: u32) callconv(cc) i32 {
    return fail(NTE_BAD_KEY);
}

// THE PROVIDER

const provider = "Microsoft Enhanced RSA and AES Cryptographic Provider";
const PROV_RSA_FULL = 1;
const PROV_RSA_AES = 24;

const Alg = struct { id: u32, bits: u32, name: []const u8, long: []const u8 };
const algs = [_]Alg{
    .{ .id = CALG_RC4, .bits = 128, .name = "RC4", .long = "RSA Data Security's RC4" },
    .{ .id = CALG_AES_128, .bits = 128, .name = "AES 128", .long = "Advanced Encryption Standard (AES-128)" },
    .{ .id = CALG_AES_256, .bits = 256, .name = "AES 256", .long = "Advanced Encryption Standard (AES-256)" },
    .{ .id = 0x8004, .bits = 160, .name = "SHA-1", .long = "Secure Hash Algorithm (SHA-1)" },
    .{ .id = 0x8003, .bits = 128, .name = "MD5", .long = "Message Digest 5 (MD5)" },
    .{ .id = 0x800C, .bits = 256, .name = "SHA-256", .long = "Secure Hash Algorithm (SHA-256)" },
    .{ .id = 0x800D, .bits = 384, .name = "SHA-384", .long = "Secure Hash Algorithm (SHA-384)" },
    .{ .id = 0x800E, .bits = 512, .name = "SHA-512", .long = "Secure Hash Algorithm (SHA-512)" },
    .{ .id = 0x8009, .bits = 0, .name = "HMAC", .long = "Hash-Based Message Authentication Code" },
};
var enum_at: usize = 0;

fn give(value: []const u8, out: ?[*]u8, len: *u32) i32 {
    const o = out orelse {
        len.* = @intCast(value.len);
        return 1;
    };
    if (len.* < value.len) {
        len.* = @intCast(value.len);
        return fail(E_MORE_DATA);
    }
    @memcpy(o[0..value.len], value);
    len.* = @intCast(value.len);
    return 1;
}

// PP_ENUMALGS (1), PP_ENUMALGS_EX (22): CRYPT_FIRST (1) starts over
pub fn CryptGetProvParam(_: usize, param: u32, out: ?[*]u8, len: ?*u32, flags: u32) callconv(cc) i32 {
    const l = len orelse return fail(E_INVALID_PARAMETER);
    var buf: [88]u8 = @splat(0);
    switch (param) {
        1, 22 => {
            if (flags & 1 != 0) enum_at = 0;
            if (enum_at >= algs.len) return fail(E_NO_MORE_ITEMS);
            const al = algs[enum_at];
            std.mem.writeInt(u32, buf[0..4], al.id, .little);
            const v: []const u8 = if (param == 1) blk: {
                std.mem.writeInt(u32, buf[4..8], al.bits, .little);
                std.mem.writeInt(u32, buf[8..12], @intCast(al.name.len + 1), .little);
                @memcpy(buf[12 .. 12 + al.name.len], al.name);
                break :blk buf[0..32];
            } else blk: {
                const min: u32 = if (al.id == CALG_RC4) 40 else al.bits;
                const max: u32 = if (al.id == CALG_RC4) 2048 else al.bits;
                std.mem.writeInt(u32, buf[4..8], al.bits, .little);
                std.mem.writeInt(u32, buf[8..12], min, .little);
                std.mem.writeInt(u32, buf[12..16], max, .little);
                std.mem.writeInt(u32, buf[20..24], @intCast(al.name.len + 1), .little);
                @memcpy(buf[24 .. 24 + al.name.len], al.name);
                std.mem.writeInt(u32, buf[44..48], @intCast(al.long.len + 1), .little);
                @memcpy(buf[48 .. 48 + al.long.len], al.long);
                break :blk buf[0..88];
            };
            if (out != null and l.* >= v.len) enum_at += 1;
            return give(v, out, l);
        },
        3, 5, 16 => {
            const v: u32 = switch (param) {
                3 => 2, // PP_IMPTYPE: CRYPT_IMPL_SOFTWARE
                5 => 0x0200, // PP_VERSION 2.0
                else => PROV_RSA_AES, // PP_PROVTYPE
            };
            std.mem.writeInt(u32, buf[0..4], v, .little);
            return give(buf[0..4], out, l);
        },
        4 => return give(provider ++ "\x00", out, l), // PP_NAME
        6, 36 => return give("ZDOS\x00", out, l), // PP_CONTAINER, PP_UNIQUE_CONTAINER
        else => return fail(NTE_BAD_TYPE),
    }
}

// Accepted (window handles, keyset descriptors, PINs ...)
pub fn CryptSetProvParam(_: usize, _: u32, _: ?[*]const u8, _: u32) callconv(cc) i32 {
    return 1;
}

// The providers installed: this one, under Windows' names for each type
const Prov = struct { name: []const u8, kind: u32 };
const provs = [_]Prov{
    .{ .name = "Microsoft Base Cryptographic Provider v1.0", .kind = PROV_RSA_FULL },
    .{ .name = "Microsoft Enhanced Cryptographic Provider v1.0", .kind = PROV_RSA_FULL },
    .{ .name = provider, .kind = PROV_RSA_AES },
    .{ .name = "Microsoft Strong Cryptographic Provider", .kind = PROV_RSA_FULL },
};

fn enumProv(index: u32, kind: ?*u32, out: ?[*]u8, len: ?*u32, wide: bool) i32 {
    if (index >= provs.len) return fail(E_NO_MORE_ITEMS);
    const l = len orelse return fail(E_INVALID_PARAMETER);
    const p = provs[index];
    if (kind) |k| k.* = p.kind;
    const unit: usize = if (wide) 2 else 1;
    const need: u32 = @intCast((p.name.len + 1) * unit);
    const o = out orelse {
        l.* = need;
        return 1;
    };
    if (l.* < need) {
        l.* = need;
        return fail(E_MORE_DATA);
    }
    for (p.name, 0..) |c, i| {
        if (wide) std.mem.writeInt(u16, o[i * 2 ..][0..2], c, .little) else o[i] = c;
    }
    if (wide) std.mem.writeInt(u16, o[p.name.len * 2 ..][0..2], 0, .little) else o[p.name.len] = 0;
    l.* = need;
    return 1;
}

pub fn CryptEnumProvidersW(index: u32, _: ?*u32, _: u32, kind: ?*u32, out: ?[*]u8, len: ?*u32) callconv(cc) i32 {
    return enumProv(index, kind, out, len, true);
}

pub fn CryptEnumProvidersA(index: u32, _: ?*u32, _: u32, kind: ?*u32, out: ?[*]u8, len: ?*u32) callconv(cc) i32 {
    return enumProv(index, kind, out, len, false);
}

// A type's default: PROV_RSA_AES's this one, PROV_RSA_FULL's the strong one
fn defaultProv(kind: u32, out: ?[*]u8, len: ?*u32, wide: bool) i32 {
    const i: u32 = switch (kind) {
        PROV_RSA_AES => 2,
        PROV_RSA_FULL => 3,
        else => return fail(0x80090017), // NTE_PROV_TYPE_NOT_DEF
    };
    return enumProv(i, null, out, len, wide);
}

pub fn CryptGetDefaultProviderW(kind: u32, _: ?*u32, _: u32, out: ?[*]u8, len: ?*u32) callconv(cc) i32 {
    return defaultProv(kind, out, len, true);
}

pub fn CryptGetDefaultProviderA(kind: u32, _: ?*u32, _: u32, out: ?[*]u8, len: ?*u32) callconv(cc) i32 {
    return defaultProv(kind, out, len, false);
}

// CNG: no asymmetric algorithms open, so no handle reaches these

const STATUS_INVALID_HANDLE: i32 = @bitCast(@as(u32, 0xC0000008));

pub fn BCryptImportKeyPair(_: ?*anyopaque, _: ?*anyopaque, _: ?[*:0]const u16, _: ?*?*anyopaque, _: ?[*]const u8, _: u32, _: u32) callconv(cc) i32 {
    return STATUS_INVALID_HANDLE;
}

pub fn BCryptFinalizeKeyPair(_: ?*anyopaque, _: u32) callconv(cc) i32 {
    return STATUS_INVALID_HANDLE;
}

pub fn BCryptVerifySignature(_: ?*anyopaque, _: ?*anyopaque, _: ?[*]const u8, _: u32, _: ?[*]const u8, _: u32, _: u32) callconv(cc) i32 {
    return STATUS_INVALID_HANDLE;
}
