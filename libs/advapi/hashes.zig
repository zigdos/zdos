// HASHES: MD5, SHA-1 and SHA-2 (Zig's) through CryptoAPI (any
// provider is the one) and CNG (algorithms by name).
// BCRYPT_ALG_HANDLE_HMAC_FLAG makes HMACs. CNG also has AES keys
// (128 and 256 bits, ECB and CBC), PBKDF2 and random bytes.
// Hash and key objects are this library's (the buffer: unused).
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../advapi.zig");
const crypt = @import("crypt.zig");
const h = std.crypto.hash;
const cc = zdos.win32.cc;
const a = zdos.allocator;

pub const Algo = enum { md5, sha1, sha256, sha384, sha512 };

pub fn digestLen(al: Algo) usize {
    return switch (al) {
        .md5 => 16,
        .sha1 => 20,
        .sha256 => 32,
        .sha384 => 48,
        .sha512 => 64,
    };
}

fn blockLen(al: Algo) usize {
    return switch (al) {
        .md5, .sha1, .sha256 => 64,
        .sha384, .sha512 => 128,
    };
}

const Ctx = union(Algo) {
    md5: h.Md5,
    sha1: h.Sha1,
    sha256: h.sha2.Sha256,
    sha384: h.sha2.Sha384,
    sha512: h.sha2.Sha512,

    fn init(al: Algo) Ctx {
        return switch (al) {
            .md5 => .{ .md5 = h.Md5.init(.{}) },
            .sha1 => .{ .sha1 = h.Sha1.init(.{}) },
            .sha256 => .{ .sha256 = h.sha2.Sha256.init(.{}) },
            .sha384 => .{ .sha384 = h.sha2.Sha384.init(.{}) },
            .sha512 => .{ .sha512 = h.sha2.Sha512.init(.{}) },
        };
    }

    pub fn update(c: *Ctx, data: []const u8) void {
        switch (c.*) {
            inline else => |*x| x.update(data),
        }
    }

    fn final(c: *Ctx, out: []u8) void {
        switch (c.*) {
            inline else => |*x| {
                var d: [@TypeOf(x.*).digest_length]u8 = undefined;
                x.final(&d);
                @memcpy(out[0..d.len], &d);
            },
        }
    }
};

// A hash (an HMAC with a key: the outer pad kept)
pub const Hash = struct {
    tag: u32 = hash_tag,
    algo: Algo,
    ctx: Ctx,
    hmac: bool = false,
    opad: [128]u8 = undefined,
    done: bool = false,
    digest: [64]u8 = undefined,
    // CALG_HMAC: the key, until HP_HMAC_INFO names the hash
    hmac_key: [128]u8 = undefined,
    hmac_key_len: usize = 0,
    waiting: bool = false,

    pub fn make(al: Algo, key: ?[]const u8) ?*Hash {
        const x = a.create(Hash) catch return null;
        x.setup(al, key);
        return x;
    }

    pub fn setup(x: *Hash, al: Algo, key: ?[]const u8) void {
        x.* = .{ .algo = al, .ctx = Ctx.init(al) };
        if (key) |k| {
            x.hmac = true;
            const bl = blockLen(al);
            var kb: [128]u8 = @splat(0);
            if (k.len > bl) {
                var c = Ctx.init(al);
                c.update(k);
                c.final(&kb);
            } else @memcpy(kb[0..k.len], k);
            var ipad: [128]u8 = undefined;
            for (0..bl) |i| {
                ipad[i] = kb[i] ^ 0x36;
                x.opad[i] = kb[i] ^ 0x5c;
            }
            x.ctx.update(ipad[0..bl]);
        }
    }

    pub fn finish(x: *Hash) []const u8 {
        const n = digestLen(x.algo);
        if (!x.done) {
            var inner: [64]u8 = undefined;
            x.ctx.final(&inner);
            if (x.hmac) {
                var o = Ctx.init(x.algo);
                o.update(x.opad[0..blockLen(x.algo)]);
                o.update(inner[0..n]);
                o.final(&x.digest);
            } else @memcpy(x.digest[0..n], inner[0..n]);
            x.done = true;
        }
        return x.digest[0..n];
    }
};

const hash_tag: u32 = 0x48534148; // "HASH"
const alg_tag: u32 = 0x47534C41; // "ALGS"

// CRYPTOAPI (CALG_ ids; one provider)

const NTE_BAD_ALGID: u32 = 0x80090008;
const NTE_BAD_HASH: u32 = 0x80090002;
const NTE_BAD_HASH_STATE: u32 = 0x8009000C;
const ERROR_MORE_DATA: u32 = 234;
const ERROR_INVALID_PARAMETER: u32 = 87;

pub fn calg(id: u32) ?Algo {
    return switch (id) {
        0x8003 => .md5,
        0x8004 => .sha1,
        0x800c => .sha256,
        0x800d => .sha384,
        0x800e => .sha512,
        else => null,
    };
}

pub fn calgOf(al: Algo) u32 {
    return switch (al) {
        .md5 => 0x8003,
        .sha1 => 0x8004,
        .sha256 => 0x800c,
        .sha384 => 0x800d,
        .sha512 => 0x800e,
    };
}

pub fn hashOf(hh: usize) ?*Hash {
    if (hh == 0) return null;
    const x: *Hash = @ptrFromInt(hh);
    return if (x.tag == hash_tag) x else null;
}

pub fn CryptAcquireContextW(out: ?*usize, _: ?[*:0]const u16, _: ?[*:0]const u16, _: u32, _: u32) callconv(cc) i32 {
    (out orelse return 0).* = 1;
    return 1;
}

pub fn CryptAcquireContextA(out: ?*usize, _: ?[*:0]const u8, _: ?[*:0]const u8, _: u32, _: u32) callconv(cc) i32 {
    (out orelse return 0).* = 1;
    return 1;
}

pub fn CryptReleaseContext(_: usize, _: u32) callconv(cc) i32 {
    return 1;
}

pub fn CryptCreateHash(_: usize, id: u32, key: usize, _: u32, out: ?*usize) callconv(cc) i32 {
    const o = out orelse {
        core.setLast(ERROR_INVALID_PARAMETER);
        return 0;
    };
    if (id == 0x8009) return createHmac(key, o);
    const al = calg(id) orelse {
        core.setLast(NTE_BAD_ALGID);
        return 0;
    };
    if (key != 0) {
        core.setLast(NTE_BAD_ALGID);
        return 0;
    }
    const x = Hash.make(al, null) orelse return 0;
    o.* = @intFromPtr(x);
    return 1;
}

// CALG_HMAC (0x8009): the key's bytes kept until HP_HMAC_INFO;
// CALG_MAC and the rest: NTE_BAD_ALGID
fn createHmac(key: usize, o: *usize) i32 {
    const k = crypt.keyBytes(key) orelse {
        core.setLast(0x80090003); // NTE_BAD_KEY
        return 0;
    };
    const x = Hash.make(.sha1, null) orelse return 0;
    const n = @min(k.len, x.hmac_key.len);
    @memcpy(x.hmac_key[0..n], k[0..n]);
    x.hmac_key_len = n;
    x.waiting = true;
    o.* = @intFromPtr(x);
    return 1;
}

pub fn CryptHashData(hh: usize, data: ?[*]const u8, n: u32, _: u32) callconv(cc) i32 {
    const x = hashOf(hh) orelse {
        core.setLast(NTE_BAD_HASH);
        return 0;
    };
    if (x.done or x.waiting) {
        core.setLast(NTE_BAD_HASH_STATE);
        return 0;
    }
    if (n > 0) x.ctx.update((data orelse return 0)[0..n]);
    return 1;
}

// HP_ALGID (1), HP_HASHVAL (2: the hash finished), HP_HASHSIZE (4)
pub fn CryptGetHashParam(hh: usize, param: u32, out: ?[*]u8, len: ?*u32, _: u32) callconv(cc) i32 {
    const x = hashOf(hh) orelse {
        core.setLast(NTE_BAD_HASH);
        return 0;
    };
    const l = len orelse {
        core.setLast(ERROR_INVALID_PARAMETER);
        return 0;
    };
    var four: [4]u8 = undefined;
    const value: []const u8 = switch (param) {
        1 => blk: {
            std.mem.writeInt(u32, &four, calgOf(x.algo), .little);
            break :blk &four;
        },
        4 => blk: {
            std.mem.writeInt(u32, &four, @intCast(digestLen(x.algo)), .little);
            break :blk &four;
        },
        2 => if (out == null) {
            l.* = @intCast(digestLen(x.algo));
            return 1;
        } else x.finish(),
        else => {
            core.setLast(ERROR_INVALID_PARAMETER);
            return 0;
        },
    };
    const o = out orelse {
        l.* = @intCast(value.len);
        return 1;
    };
    if (l.* < value.len) {
        l.* = @intCast(value.len);
        core.setLast(ERROR_MORE_DATA);
        return 0;
    }
    @memcpy(o[0..value.len], value);
    l.* = @intCast(value.len);
    return 1;
}

pub fn CryptDestroyHash(hh: usize) callconv(cc) i32 {
    const x = hashOf(hh) orelse return 0;
    x.tag = 0;
    a.destroy(x);
    return 1;
}

pub fn CryptDuplicateHash(hh: usize, _: ?*u32, _: u32, out: ?*usize) callconv(cc) i32 {
    const x = hashOf(hh) orelse return 0;
    const y = a.create(Hash) catch return 0;
    y.* = x.*;
    (out orelse return 0).* = @intFromPtr(y);
    return 1;
}

// CNG (BCrypt*): NTSTATUS answers

const STATUS_SUCCESS: i32 = 0;
const STATUS_INVALID_HANDLE: i32 = @bitCast(@as(u32, 0xC0000008));
const STATUS_INVALID_PARAMETER: i32 = @bitCast(@as(u32, 0xC000000D));
const STATUS_BUFFER_TOO_SMALL: i32 = @bitCast(@as(u32, 0xC0000023));
const STATUS_NOT_SUPPORTED: i32 = @bitCast(@as(u32, 0xC00000BB));
const STATUS_NOT_FOUND: i32 = @bitCast(@as(u32, 0xC0000225));
const STATUS_NO_MEMORY: i32 = @bitCast(@as(u32, 0xC0000017));

// A provider: a hash's, or AES (cipher) with its chaining mode
const Provider = struct { tag: u32 = alg_tag, algo: Algo, hmac: bool, cipher: bool = false, cbc: bool = true };

fn wide(p: ?[*:0]const u16, buf: []u8) []const u8 {
    const s = p orelse return buf[0..0];
    var n: usize = 0;
    while (s[n] != 0 and n < buf.len) : (n += 1) buf[n] = if (s[n] < 0x80) @intCast(s[n]) else '?';
    return buf[0..n];
}

fn providerOf(p: ?*anyopaque) ?*Provider {
    const x: *Provider = @ptrCast(@alignCast(p orelse return null));
    return if (x.tag == alg_tag) x else null;
}

pub fn BCryptOpenAlgorithmProvider(out: ?*?*anyopaque, id: ?[*:0]const u16, _: ?[*:0]const u16, flags: u32) callconv(cc) i32 {
    const o = out orelse return STATUS_INVALID_PARAMETER;
    var b: [16]u8 = undefined;
    const name = wide(id, &b);
    const names = [_]struct { n: []const u8, al: Algo }{
        .{ .n = "MD5", .al = .md5 },       .{ .n = "SHA1", .al = .sha1 },
        .{ .n = "SHA256", .al = .sha256 }, .{ .n = "SHA384", .al = .sha384 },
        .{ .n = "SHA512", .al = .sha512 },
    };
    const is_aes = std.ascii.eqlIgnoreCase(name, "AES");
    const rng = std.ascii.eqlIgnoreCase(name, "RNG");
    const al = for (names) |x| {
        if (std.ascii.eqlIgnoreCase(x.n, name)) break x.al;
    } else if (is_aes or rng) Algo.sha1 else return STATUS_NOT_FOUND;
    const p = a.create(Provider) catch return STATUS_NO_MEMORY;
    p.* = .{ .algo = al, .hmac = flags & 0x8 != 0, .cipher = is_aes };
    o.* = p;
    return STATUS_SUCCESS;
}

pub fn BCryptCloseAlgorithmProvider(hp: ?*anyopaque, _: u32) callconv(cc) i32 {
    const p = providerOf(hp) orelse return STATUS_INVALID_HANDLE;
    p.tag = 0;
    a.destroy(p);
    return STATUS_SUCCESS;
}

// ObjectLength, HashDigestLength, HashBlockLength (AES: BlockLength,
// KeyLength of a key, in bits): a DWORD each
pub fn BCryptGetProperty(obj: ?*anyopaque, prop: ?[*:0]const u16, out: ?[*]u8, n: u32, got: ?*u32, _: u32) callconv(cc) i32 {
    var b: [24]u8 = undefined;
    const name = wide(prop, &b);
    const cipher_key = keyOf(obj);
    if (cipher_key != null or (if (providerOf(obj)) |p| p.cipher else false)) {
        const v: u32 = if (std.mem.eql(u8, name, "ObjectLength"))
            @sizeOf(Key)
        else if (std.mem.eql(u8, name, "BlockLength"))
            16
        else if (std.mem.eql(u8, name, "KeyLength") and cipher_key != null)
            @intCast(cipher_key.?.len * 8)
        else
            return STATUS_NOT_SUPPORTED;
        if (got) |g| g.* = 4;
        const o = out orelse return STATUS_SUCCESS;
        if (n < 4) return STATUS_BUFFER_TOO_SMALL;
        std.mem.writeInt(u32, o[0..4], v, .little);
        return STATUS_SUCCESS;
    }
    const al: Algo = if (providerOf(obj)) |p| p.algo else if (hashOf(@intFromPtr(obj))) |x| x.algo else return STATUS_INVALID_HANDLE;
    const v: usize = if (std.mem.eql(u8, name, "ObjectLength"))
        @sizeOf(Hash)
    else if (std.mem.eql(u8, name, "HashDigestLength"))
        digestLen(al)
    else if (std.mem.eql(u8, name, "HashBlockLength"))
        blockLen(al)
    else
        return STATUS_NOT_SUPPORTED;
    if (got) |g| g.* = 4;
    const o = out orelse return STATUS_SUCCESS;
    if (n < 4) return STATUS_BUFFER_TOO_SMALL;
    std.mem.writeInt(u32, o[0..4], @intCast(v), .little);
    return STATUS_SUCCESS;
}

pub fn BCryptCreateHash(hp: ?*anyopaque, out: ?*?*anyopaque, _: ?[*]u8, _: u32, secret: ?[*]const u8, secret_len: u32, _: u32) callconv(cc) i32 {
    const p = providerOf(hp) orelse return STATUS_INVALID_HANDLE;
    if (p.cipher) return STATUS_NOT_SUPPORTED;
    const o = out orelse return STATUS_INVALID_PARAMETER;
    const key: ?[]const u8 = if (p.hmac) (if (secret) |s| s[0..secret_len] else &.{}) else null;
    const x = Hash.make(p.algo, key) orelse return STATUS_NO_MEMORY;
    o.* = x;
    return STATUS_SUCCESS;
}

pub fn BCryptHashData(hh: ?*anyopaque, data: ?[*]const u8, n: u32, _: u32) callconv(cc) i32 {
    const x = hashOf(@intFromPtr(hh)) orelse return STATUS_INVALID_HANDLE;
    if (x.done) return STATUS_INVALID_PARAMETER;
    if (n > 0) x.ctx.update((data orelse return STATUS_INVALID_PARAMETER)[0..n]);
    return STATUS_SUCCESS;
}

pub fn BCryptFinishHash(hh: ?*anyopaque, out: ?[*]u8, n: u32, _: u32) callconv(cc) i32 {
    const x = hashOf(@intFromPtr(hh)) orelse return STATUS_INVALID_HANDLE;
    const d = x.finish();
    if (n != d.len) return STATUS_INVALID_PARAMETER;
    @memcpy((out orelse return STATUS_INVALID_PARAMETER)[0..n], d);
    return STATUS_SUCCESS;
}

pub fn BCryptDestroyHash(hh: ?*anyopaque) callconv(cc) i32 {
    const x = hashOf(@intFromPtr(hh)) orelse return STATUS_INVALID_HANDLE;
    x.tag = 0;
    a.destroy(x);
    return STATUS_SUCCESS;
}

pub fn BCryptHash(hp: ?*anyopaque, secret: ?[*]const u8, secret_len: u32, data: ?[*]const u8, n: u32, out: ?[*]u8, out_len: u32) callconv(cc) i32 {
    var hh: ?*anyopaque = null;
    const r = BCryptCreateHash(hp, &hh, null, 0, secret, secret_len, 0);
    if (r != STATUS_SUCCESS) return r;
    defer _ = BCryptDestroyHash(hh);
    const r2 = BCryptHashData(hh, data, n, 0);
    if (r2 != STATUS_SUCCESS) return r2;
    return BCryptFinishHash(hh, out, out_len, 0);
}

// RANDOM BYTES: RtlGenRandom's, whatever the provider

pub fn BCryptGenRandom(_: ?*anyopaque, out: ?[*]u8, n: u32, _: u32) callconv(cc) i32 {
    if (n == 0) return STATUS_SUCCESS;
    if (core.SystemFunction036(out orelse return STATUS_INVALID_PARAMETER, n) == 0) return STATUS_INVALID_PARAMETER;
    return STATUS_SUCCESS;
}

// PBKDF2 with an HMAC of the provider's hash

pub fn BCryptDeriveKeyPBKDF2(hp: ?*anyopaque, pw: ?[*]const u8, pw_len: u32, salt: ?[*]const u8, salt_len: u32, rounds: u64, out: ?[*]u8, out_len: u32, _: u32) callconv(cc) i32 {
    const p = providerOf(hp) orelse return STATUS_INVALID_HANDLE;
    if (p.cipher or rounds == 0 or rounds > std.math.maxInt(u32)) return STATUS_INVALID_PARAMETER;
    const dk = (out orelse return STATUS_INVALID_PARAMETER)[0..out_len];
    const password: []const u8 = if (pw) |x| x[0..pw_len] else &.{};
    const s: []const u8 = if (salt) |x| x[0..salt_len] else &.{};
    const hm = std.crypto.auth.hmac;
    const r: u32 = @intCast(rounds);
    (switch (p.algo) {
        .md5 => std.crypto.pwhash.pbkdf2(dk, password, s, r, hm.HmacMd5),
        .sha1 => std.crypto.pwhash.pbkdf2(dk, password, s, r, hm.HmacSha1),
        .sha256 => std.crypto.pwhash.pbkdf2(dk, password, s, r, hm.sha2.HmacSha256),
        .sha384 => std.crypto.pwhash.pbkdf2(dk, password, s, r, hm.sha2.HmacSha384),
        .sha512 => std.crypto.pwhash.pbkdf2(dk, password, s, r, hm.sha2.HmacSha512),
    }) catch return STATUS_INVALID_PARAMETER;
    return STATUS_SUCCESS;
}

// AES KEYS: 128 or 256 bits (Zig has no AES-192), ECB or CBC as
// the provider's or the key's ChainingMode says; BCRYPT_BLOCK_PADDING
// (1) pads PKCS #7

const key_tag: u32 = 0x5359454B; // "KEYS"
const STATUS_INVALID_BUFFER_SIZE: i32 = @bitCast(@as(u32, 0xC0000206));
const STATUS_DATA_ERROR: i32 = @bitCast(@as(u32, 0xC000003E));
const BCRYPT_BLOCK_PADDING: u32 = 1;
const aes = std.crypto.core.aes;

const Key = struct {
    tag: u32 = key_tag,
    bytes: [32]u8 = undefined,
    len: usize,
    cbc: bool,

    fn encrypt(k: *const Key, out: *[16]u8, in: *const [16]u8) void {
        if (k.len == 16) aes.Aes128.initEnc(k.bytes[0..16].*).encrypt(out, in) else aes.Aes256.initEnc(k.bytes).encrypt(out, in);
    }

    fn decrypt(k: *const Key, out: *[16]u8, in: *const [16]u8) void {
        if (k.len == 16) aes.Aes128.initDec(k.bytes[0..16].*).decrypt(out, in) else aes.Aes256.initDec(k.bytes).decrypt(out, in);
    }
};

fn keyOf(p: ?*anyopaque) ?*Key {
    const x: *Key = @ptrCast(@alignCast(p orelse return null));
    return if (x.tag == key_tag) x else null;
}

pub fn BCryptGenerateSymmetricKey(hp: ?*anyopaque, out: ?*?*anyopaque, _: ?[*]u8, _: u32, secret: ?[*]const u8, secret_len: u32, _: u32) callconv(cc) i32 {
    const p = providerOf(hp) orelse return STATUS_INVALID_HANDLE;
    if (!p.cipher) return STATUS_NOT_SUPPORTED;
    const o = out orelse return STATUS_INVALID_PARAMETER;
    if (secret_len != 16 and secret_len != 32) return STATUS_NOT_SUPPORTED;
    const k = a.create(Key) catch return STATUS_NO_MEMORY;
    k.* = .{ .len = secret_len, .cbc = p.cbc };
    @memcpy(k.bytes[0..secret_len], (secret orelse return STATUS_INVALID_PARAMETER)[0..secret_len]);
    o.* = k;
    return STATUS_SUCCESS;
}

pub fn BCryptDestroyKey(hk: ?*anyopaque) callconv(cc) i32 {
    const k = keyOf(hk) orelse return STATUS_INVALID_HANDLE;
    std.crypto.secureZero(u8, &k.bytes);
    k.tag = 0;
    a.destroy(k);
    return STATUS_SUCCESS;
}

// ChainingMode ("ChainingModeCBC", "ChainingModeECB"), of an AES
// provider or key; other properties: not supported
pub fn BCryptSetProperty(obj: ?*anyopaque, prop: ?[*:0]const u16, in: ?[*]const u8, n: u32, _: u32) callconv(cc) i32 {
    var b: [24]u8 = undefined;
    if (!std.mem.eql(u8, wide(prop, &b), "ChainingMode")) return STATUS_NOT_SUPPORTED;
    const v: [*:0]const u16 = @ptrCast(@alignCast(in orelse return STATUS_INVALID_PARAMETER));
    _ = n;
    var vb: [32]u8 = undefined;
    const mode = wide(v, &vb);
    const cbc = if (std.mem.eql(u8, mode, "ChainingModeCBC")) true else if (std.mem.eql(u8, mode, "ChainingModeECB")) false else return STATUS_NOT_SUPPORTED;
    if (keyOf(obj)) |k| {
        k.cbc = cbc;
    } else if (providerOf(obj)) |p| {
        if (!p.cipher) return STATUS_NOT_SUPPORTED;
        p.cbc = cbc;
    } else return STATUS_INVALID_HANDLE;
    return STATUS_SUCCESS;
}

// The result's size, with no output buffer; CBC's IV (16 bytes)
// left as the last block, for the next call
pub fn BCryptEncrypt(hk: ?*anyopaque, in: ?[*]const u8, n: u32, _: ?*anyopaque, iv: ?[*]u8, iv_len: u32, out: ?[*]u8, out_len: u32, got: ?*u32, flags: u32) callconv(cc) i32 {
    const k = keyOf(hk) orelse return STATUS_INVALID_HANDLE;
    const pad = flags & BCRYPT_BLOCK_PADDING != 0;
    if (!pad and n % 16 != 0) return STATUS_INVALID_BUFFER_SIZE;
    const total: u32 = if (pad) (n / 16 + 1) * 16 else n;
    const r = got orelse return STATUS_INVALID_PARAMETER;
    r.* = total;
    const o = out orelse return STATUS_SUCCESS;
    if (out_len < total) return STATUS_BUFFER_TOO_SMALL;
    if (k.cbc and (iv == null or iv_len != 16)) return STATUS_INVALID_PARAMETER;
    const src: [*]const u8 = in orelse if (n == 0) @ptrCast(&k.bytes) else return STATUS_INVALID_PARAMETER;
    var chain: [16]u8 = if (k.cbc) iv.?[0..16].* else @splat(0);
    var i: u32 = 0;
    while (i < total) : (i += 16) {
        var blk: [16]u8 = undefined;
        for (0..16) |j| {
            const at = i + j;
            blk[j] = if (at < n) src[at] else @intCast(total - n);
        }
        if (k.cbc) {
            for (&blk, chain) |*x, c| x.* ^= c;
        }
        var enc: [16]u8 = undefined;
        k.encrypt(&enc, &blk);
        @memcpy(o[i..][0..16], &enc);
        chain = enc;
    }
    if (k.cbc) @memcpy(iv.?[0..16], &chain);
    return STATUS_SUCCESS;
}

// Its partner: with padding, the padding taken off again
pub fn BCryptDecrypt(hk: ?*anyopaque, in: ?[*]const u8, n: u32, _: ?*anyopaque, iv: ?[*]u8, iv_len: u32, out: ?[*]u8, out_len: u32, got: ?*u32, flags: u32) callconv(cc) i32 {
    const k = keyOf(hk) orelse return STATUS_INVALID_HANDLE;
    const pad = flags & BCRYPT_BLOCK_PADDING != 0;
    if (n % 16 != 0) return STATUS_INVALID_BUFFER_SIZE;
    const r = got orelse return STATUS_INVALID_PARAMETER;
    if (k.cbc and (iv == null or iv_len != 16)) return STATUS_INVALID_PARAMETER;
    const src = in orelse return STATUS_INVALID_PARAMETER;
    const o = out orelse {
        r.* = n;
        return STATUS_SUCCESS;
    };
    // into a copy first (the padding decides the length):
    const tmp = a.alloc(u8, n) catch return STATUS_NO_MEMORY;
    defer a.free(tmp);
    var chain: [16]u8 = if (k.cbc) iv.?[0..16].* else @splat(0);
    var i: u32 = 0;
    while (i < n) : (i += 16) {
        const c = src[i..][0..16].*;
        var d: [16]u8 = undefined;
        k.decrypt(&d, &c);
        if (k.cbc) {
            for (&d, chain) |*x, ch| x.* ^= ch;
        }
        @memcpy(tmp[i..][0..16], &d);
        chain = c;
    }
    var len = n;
    if (pad) {
        const p = if (n > 0) tmp[n - 1] else 0;
        if (p == 0 or p > 16 or p > n) return STATUS_DATA_ERROR;
        len = n - p;
    }
    r.* = len;
    if (out_len < len) return STATUS_BUFFER_TOO_SMALL;
    @memcpy(o[0..len], tmp[0..len]);
    if (k.cbc) @memcpy(iv.?[0..16], &chain);
    return STATUS_SUCCESS;
}

// MORE OF CNG: hashes duplicated, the algorithms listed, AES keys
// exported and imported (BCRYPT_KEY_DATA_BLOB; the opaque blob is
// the same here), no key pairs (no RSA, no ECC)

pub fn BCryptDuplicateHash(hh: ?*anyopaque, out: ?*?*anyopaque, _: ?[*]u8, _: u32, _: u32) callconv(cc) i32 {
    const x = hashOf(@intFromPtr(hh)) orelse return STATUS_INVALID_HANDLE;
    const o = out orelse return STATUS_INVALID_PARAMETER;
    const y = a.create(Hash) catch return STATUS_NO_MEMORY;
    y.* = x.*;
    o.* = y;
    return STATUS_SUCCESS;
}

pub fn BCryptGetFipsAlgorithmMode(on: ?*u8) callconv(cc) i32 {
    (on orelse return STATUS_INVALID_PARAMETER).* = 0;
    return STATUS_SUCCESS;
}

pub fn BCryptGenerateKeyPair(_: ?*anyopaque, _: ?*?*anyopaque, _: u32, _: u32) callconv(cc) i32 {
    return STATUS_NOT_SUPPORTED;
}

// BCRYPT_ALGORITHM_IDENTIFIER: the name, its class, flags
const AlgId = extern struct { name: [*:0]const u16, class: u32, flags: u32 };
const Listed = struct { name: []const u8, ops: u32, class: u32 };
const listed = [_]Listed{
    .{ .name = "AES", .ops = 0x1, .class = 0x1 }, // BCRYPT_CIPHER_INTERFACE
    .{ .name = "MD5", .ops = 0x2, .class = 0x2 }, // BCRYPT_HASH_INTERFACE
    .{ .name = "SHA1", .ops = 0x2, .class = 0x2 },
    .{ .name = "SHA256", .ops = 0x2, .class = 0x2 },
    .{ .name = "SHA384", .ops = 0x2, .class = 0x2 },
    .{ .name = "SHA512", .ops = 0x2, .class = 0x2 },
    .{ .name = "RNG", .ops = 0x20, .class = 0x6 }, // BCRYPT_RNG_INTERFACE
};

// The list and its names in one block, for BCryptFreeBuffer (its
// size kept before it)
pub fn BCryptEnumAlgorithms(ops: u32, count: ?*u32, out: ?*?*anyopaque, _: u32) callconv(cc) i32 {
    const c = count orelse return STATUS_INVALID_PARAMETER;
    const o = out orelse return STATUS_INVALID_PARAMETER;
    var n: usize = 0;
    var chars: usize = 0;
    for (listed) |l| if (ops == 0 or l.ops & ops != 0) {
        n += 1;
        chars += l.name.len + 1;
    };
    const size = 16 + n * @sizeOf(AlgId) + chars * 2;
    const raw = a.alignedAlloc(u8, 16, size) catch return STATUS_NO_MEMORY;
    std.mem.writeInt(usize, raw[0..@sizeOf(usize)], size, .little);
    const ids: [*]AlgId = @ptrCast(@alignCast(raw.ptr + 16));
    var text: [*]u16 = @ptrCast(@alignCast(raw.ptr + 16 + n * @sizeOf(AlgId)));
    var k: usize = 0;
    for (listed) |l| if (ops == 0 or l.ops & ops != 0) {
        for (l.name, 0..) |ch, i| text[i] = ch;
        text[l.name.len] = 0;
        ids[k] = .{ .name = @ptrCast(text), .class = l.class, .flags = 0 };
        text += l.name.len + 1;
        k += 1;
    };
    c.* = @intCast(n);
    o.* = ids;
    return STATUS_SUCCESS;
}

pub fn BCryptFreeBuffer(p: ?*anyopaque) callconv(cc) void {
    const q: [*]align(16) u8 = @alignCast(@as([*]u8, @ptrCast(p orelse return)) - 16);
    const size = std.mem.readInt(usize, q[0..@sizeOf(usize)], .little);
    a.free(q[0..size]);
}

// BCRYPT_KEY_DATA_BLOB_HEADER (magic "KDBM", version 1, key
// length), then the key
const KDBM: u32 = 0x4d42444b;

fn wideIs(p: ?[*:0]const u16, s: []const u8) bool {
    var b: [32]u8 = undefined;
    return std.mem.eql(u8, wide(p, &b), s);
}

fn keyBlob(kind: ?[*:0]const u16) bool {
    return wideIs(kind, "KeyDataBlob") or wideIs(kind, "OpaqueKeyBlob");
}

pub fn BCryptExportKey(hk: ?*anyopaque, wrap: ?*anyopaque, kind: ?[*:0]const u16, out: ?[*]u8, n: u32, got: ?*u32, _: u32) callconv(cc) i32 {
    const k = keyOf(hk) orelse return STATUS_INVALID_HANDLE;
    if (wrap != null or !keyBlob(kind)) return STATUS_NOT_SUPPORTED;
    const r = got orelse return STATUS_INVALID_PARAMETER;
    const need: u32 = @intCast(12 + k.len);
    r.* = need;
    const o = out orelse return STATUS_SUCCESS;
    if (n < need) return STATUS_BUFFER_TOO_SMALL;
    std.mem.writeInt(u32, o[0..4], KDBM, .little);
    std.mem.writeInt(u32, o[4..8], 1, .little);
    std.mem.writeInt(u32, o[8..12], @intCast(k.len), .little);
    @memcpy(o[12..need], k.bytes[0..k.len]);
    return STATUS_SUCCESS;
}

pub fn BCryptImportKey(hp: ?*anyopaque, wrap: ?*anyopaque, kind: ?[*:0]const u16, out: ?*?*anyopaque, obj: ?[*]u8, obj_len: u32, in: ?[*]const u8, n: u32, flags: u32) callconv(cc) i32 {
    if (wrap != null or !keyBlob(kind)) return STATUS_NOT_SUPPORTED;
    const b = in orelse return STATUS_INVALID_PARAMETER;
    if (n < 12 or std.mem.readInt(u32, b[0..4], .little) != KDBM) return STATUS_INVALID_PARAMETER;
    const len = std.mem.readInt(u32, b[8..12], .little);
    if (n < 12 + len) return STATUS_INVALID_PARAMETER;
    return BCryptGenerateSymmetricKey(hp, out, obj, obj_len, b + 12, len, flags);
}
