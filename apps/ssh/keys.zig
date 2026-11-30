// SSH key files as OpenSSH writes them:
// "openssh-key-v1" Ed25519 and RSA keys (passphrase: bcrypt +
// aes256-ctr), public key lines, authorized_keys and known_hosts.
// A user's key signs a login: Ed25519's, or RSA's as rsa-sha2-256.
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const wire = @import("wire.zig");
const transport = @import("transport.zig");

const zc = @import("../zdos/zcrypt.zig"); // ZCRYPT.ZDL
const Ed25519 = zc.Ed25519;
const b64 = std.base64.standard;

pub const Error = error{ BadKeyFile, NeedPassphrase, WrongPassphrase, UnsupportedKey, EncryptedPem } || wire.Error || zdos.Error;

// Why a key file can't be used, for a person
pub fn why(err: anyerror) []const u8 {
    return switch (err) {
        error.UnsupportedKey => "a kind of key this SSH doesn't use (Ed25519 and RSA it does)",
        error.EncryptedPem => "an older encrypted key format: ssh-keygen -p -f FILE rewrites it as OpenSSH's",
        error.BadKeyFile => "not a private key file this SSH reads",
        error.WrongPassphrase => "wrong passphrase",
        else => @errorName(err),
    };
}

const begin_line = "-----BEGIN OPENSSH PRIVATE KEY-----";
const end_line = "-----END OPENSSH PRIVATE KEY-----";
const magic = "openssh-key-v1\x00";

// A small file.
pub fn readFile(path: []const u8, buf: []u8) zdos.Error![]u8 {
    const f = try zdos.open(path, .read);
    defer f.close();
    var len: usize = 0;
    while (len < buf.len) {
        const n = try f.read(buf[len..]);
        if (n == 0) break;
        len += n;
    }
    return buf[0..len];
}

// RSA KEYS: the modulus, public and private exponents (big endian,
// no leading zeros), up to 4096 bits
pub const rsa_bytes = 512;

pub const Rsa = struct {
    n_buf: [rsa_bytes]u8 = undefined,
    e_buf: [8]u8 = undefined,
    d_buf: [rsa_bytes]u8 = undefined,
    n_len: usize = 0,
    e_len: usize = 0,
    d_len: usize = 0,

    pub fn n(k: *const Rsa) []const u8 {
        return k.n_buf[0..k.n_len];
    }
    pub fn e(k: *const Rsa) []const u8 {
        return k.e_buf[0..k.e_len];
    }
    pub fn d(k: *const Rsa) []const u8 {
        return k.d_buf[0..k.d_len];
    }
};

// A user's key, either kind
pub const Key = union(enum) {
    ed25519: Ed25519.KeyPair,
    rsa: Rsa,

    pub fn wipe(k: *Key) void {
        std.crypto.secureZero(u8, std.mem.asBytes(k));
    }

    // The algorithm a login names: "ssh-ed25519", "rsa-sha2-256"
    pub fn algorithm(k: *const Key) []const u8 {
        return switch (k.*) {
            .ed25519 => "ssh-ed25519",
            .rsa => "rsa-sha2-256",
        };
    }

    // The public key as SSH sends it
    pub fn publicBlob(k: *const Key, buf: []u8) Error![]const u8 {
        switch (k.*) {
            .ed25519 => |kp| {
                if (buf.len < 51) return error.BadKeyFile;
                transport.ed25519Blob(kp.public_key.toBytes(), buf[0..51]);
                return buf[0..51];
            },
            .rsa => |*r| {
                var w = wire.Writer.init(buf);
                try w.string("ssh-rsa");
                try w.mpint(r.e());
                try w.mpint(r.n());
                return w.slice();
            },
        }
    }

    // data signed, as the signature blob a login sends
    pub fn sign(k: *const Key, data: []const u8, buf: []u8) Error![]const u8 {
        var w = wire.Writer.init(buf);
        try w.string(k.algorithm());
        switch (k.*) {
            .ed25519 => |kp| {
                const sig = kp.sign(data, null) catch return error.BadKeyFile;
                try w.string(&sig.toBytes());
            },
            .rsa => |*r| {
                var out: [rsa_bytes]u8 = undefined;
                const s = try rsaSign(r, data, &out);
                try w.string(s);
            },
        }
        return w.slice();
    }
};

// RSASSA-PKCS1-v1_5 with SHA-256 (RFC 8017, 8.2.1): the hash in its
// DigestInfo, padded with 0xFF to the modulus' length, to the d-th
// power (constant time)
fn rsaSign(k: *const Rsa, data: []const u8, out: *[rsa_bytes]u8) Error![]const u8 {
    const digest_info = [_]u8{ 0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20 };
    const size = k.n().len;
    if (size < digest_info.len + 32 + 11) return error.UnsupportedKey;
    var em: [rsa_bytes]u8 = undefined;
    em[0] = 0;
    em[1] = 1;
    const ps = size - 3 - digest_info.len - 32;
    @memset(em[2 .. 2 + ps], 0xFF);
    em[2 + ps] = 0;
    @memcpy(em[3 + ps ..][0..digest_info.len], &digest_info);
    std.crypto.hash.sha2.Sha256.hash(data, em[size - 32 ..][0..32], .{});
    const M = std.crypto.ff.Modulus(rsa_bytes * 8);
    const m = M.fromBytes(k.n(), .big) catch return error.UnsupportedKey;
    const x = M.Fe.fromBytes(m, em[0..size], .big) catch return error.UnsupportedKey;
    const y = m.powWithEncodedExponent(x, k.d(), .big) catch return error.UnsupportedKey;
    y.toBytes(out[0..size], .big) catch return error.UnsupportedKey;
    return out[0..size];
}

// passphrase null: NeedPassphrase if it has one.
pub fn loadPrivate(path: []const u8, passphrase: ?[]const u8) Error!Key {
    var text_buf: [8192]u8 = undefined;
    const text = try readFile(path, &text_buf);
    defer std.crypto.secureZero(u8, &text_buf);
    // PEM's RSA keys (PKCS #1, PKCS #8), as older ssh-keygen wrote:
    if (std.mem.indexOf(u8, text, begin_line) == null) return loadPem(text);
    const b = std.mem.indexOf(u8, text, begin_line) orelse return error.BadKeyFile;
    const e = std.mem.indexOf(u8, text, end_line) orelse return error.BadKeyFile;
    if (e < b) return error.BadKeyFile;
    var clean: [6000]u8 = undefined;
    defer std.crypto.secureZero(u8, &clean);
    var n: usize = 0;
    for (text[b + begin_line.len .. e]) |c| {
        if (c == '\r' or c == '\n' or c == ' ' or c == '\t') continue;
        if (n == clean.len) return error.BadKeyFile;
        clean[n] = c;
        n += 1;
    }
    var raw: [4500]u8 = undefined;
    defer std.crypto.secureZero(u8, &raw);
    const len = b64.Decoder.calcSizeForSlice(clean[0..n]) catch return error.BadKeyFile;
    if (len > raw.len) return error.BadKeyFile;
    b64.Decoder.decode(raw[0..len], clean[0..n]) catch return error.BadKeyFile;
    return parsePrivate(raw[0..len], passphrase);
}

// PEM: "BEGIN RSA PRIVATE KEY" (PKCS #1) or "BEGIN PRIVATE KEY"
// (PKCS #8 holding one), not encrypted
fn loadPem(text: []const u8) Error!Key {
    const heads = [_][]const u8{ "-----BEGIN RSA PRIVATE KEY-----", "-----BEGIN PRIVATE KEY-----" };
    for (heads, 0..) |head, kind| {
        const b = std.mem.indexOf(u8, text, head) orelse continue;
        if (std.mem.indexOf(u8, text, "ENCRYPTED") != null) return error.EncryptedPem;
        const e = std.mem.indexOfPos(u8, text, b, "-----END") orelse return error.BadKeyFile;
        var clean: [6000]u8 = undefined;
        defer std.crypto.secureZero(u8, &clean);
        var n: usize = 0;
        for (text[b + head.len .. e]) |c| {
            if (c == '\r' or c == '\n' or c == ' ' or c == '\t') continue;
            if (n == clean.len) return error.BadKeyFile;
            clean[n] = c;
            n += 1;
        }
        var der: [4500]u8 = undefined;
        defer std.crypto.secureZero(u8, &der);
        const len = b64.Decoder.calcSizeForSlice(clean[0..n]) catch return error.BadKeyFile;
        if (len > der.len) return error.BadKeyFile;
        b64.Decoder.decode(der[0..len], clean[0..n]) catch return error.BadKeyFile;
        var d = Der{ .data = der[0..len] };
        var top = try d.seq();
        if (kind == 1) {
            // PrivateKeyInfo: version, the algorithm, the key in an
            // octet string
            _ = try top.int();
            _ = try top.tagged(0x30);
            var inner = Der{ .data = try top.tagged(0x04) };
            top = try inner.seq();
        }
        // RSAPrivateKey: version, n, e, d, ...
        _ = try top.int();
        const modulus = try top.int();
        const pub_e = try top.int();
        const priv_d = try top.int();
        if (modulus.len > rsa_bytes or pub_e.len > 8 or priv_d.len > rsa_bytes or modulus.len == 0) return error.UnsupportedKey;
        var k: Rsa = .{ .n_len = modulus.len, .e_len = pub_e.len, .d_len = priv_d.len };
        @memcpy(k.n_buf[0..modulus.len], modulus);
        @memcpy(k.e_buf[0..pub_e.len], pub_e);
        @memcpy(k.d_buf[0..priv_d.len], priv_d);
        return .{ .rsa = k };
    }
    return error.BadKeyFile;
}

// DER, the little of it a key needs
const Der = struct {
    data: []const u8,
    at: usize = 0,

    // The next element of tag t: its contents
    fn tagged(d: *Der, t: u8) Error![]const u8 {
        if (d.at + 2 > d.data.len or d.data[d.at] != t) return error.BadKeyFile;
        var len: usize = d.data[d.at + 1];
        var i = d.at + 2;
        if (len & 0x80 != 0) {
            const k = len & 0x7F;
            if (k == 0 or k > 3 or i + k > d.data.len) return error.BadKeyFile;
            len = 0;
            for (d.data[i .. i + k]) |c| len = len << 8 | c;
            i += k;
        }
        if (i + len > d.data.len) return error.BadKeyFile;
        d.at = i + len;
        return d.data[i .. i + len];
    }

    fn seq(d: *Der) Error!Der {
        return .{ .data = try d.tagged(0x30) };
    }

    // An INTEGER, its leading zeros gone
    fn int(d: *Der) Error![]const u8 {
        var v = try d.tagged(0x02);
        while (v.len > 1 and v[0] == 0) v = v[1..];
        return v;
    }
};

// THE SERVER'S SIDE: a user key's signature checked. alg: the
// login's (ssh-ed25519, rsa-sha2-256, rsa-sha2-512), blob the key's,
// sig_blob the signature's
// A login's algorithm for that kind of key (an RSA key: SHA-2 only)
pub fn algorithmFits(alg: []const u8, blob: []const u8) bool {
    var br = wire.Reader.init(blob);
    const kind = br.string() catch return false;
    if (std.mem.eql(u8, alg, "ssh-ed25519")) return std.mem.eql(u8, kind, "ssh-ed25519");
    if (std.mem.eql(u8, alg, "rsa-sha2-256") or std.mem.eql(u8, alg, "rsa-sha2-512")) return std.mem.eql(u8, kind, "ssh-rsa");
    return false;
}

pub fn verify(alg: []const u8, blob: []const u8, data: []const u8, sig_blob: []const u8) bool {
    var br = wire.Reader.init(blob);
    const kind = br.string() catch return false;
    var sr = wire.Reader.init(sig_blob);
    if (!std.mem.eql(u8, sr.string() catch return false, alg)) return false;
    const sig = sr.string() catch return false;
    if (std.mem.eql(u8, alg, "ssh-ed25519")) {
        if (!std.mem.eql(u8, kind, "ssh-ed25519")) return false;
        const pk = br.string() catch return false;
        if (pk.len != 32 or sig.len != 64) return false;
        const key = Ed25519.PublicKey.fromBytes(pk[0..32].*) catch return false;
        Ed25519.Signature.fromBytes(sig[0..64].*).verify(data, key) catch return false;
        return true;
    }
    if (!std.mem.eql(u8, kind, "ssh-rsa")) return false;
    const e = br.mpint() catch return false;
    const n = br.mpint() catch return false;
    return rsaVerify(n, e, data, sig, std.mem.eql(u8, alg, "rsa-sha2-512"));
}

// RSASSA-PKCS1-v1_5 (RFC 8017, 8.2.2): sig to the e-th power must be
// the padded DigestInfo of data's hash. At least 1024 bits, as
// OpenSSH asks
fn rsaVerify(n: []const u8, e: []const u8, data: []const u8, sig_in: []const u8, sha512: bool) bool {
    const size = n.len;
    if (size < 128 or size > rsa_bytes or e.len == 0 or e.len > 8 or sig_in.len > size) return false;
    // a signature with leading zeros dropped: put back
    var sig_buf: [rsa_bytes]u8 = @splat(0);
    @memcpy(sig_buf[size - sig_in.len .. size], sig_in);
    const M = std.crypto.ff.Modulus(rsa_bytes * 8);
    const m = M.fromBytes(n, .big) catch return false;
    const s = M.Fe.fromBytes(m, sig_buf[0..size], .big) catch return false;
    const pe = M.Fe.fromBytes(m, e, .big) catch return false;
    const y = m.powPublic(s, pe) catch return false;
    var got: [rsa_bytes]u8 = undefined;
    y.toBytes(got[0..size], .big) catch return false;
    const info256 = [_]u8{ 0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20 };
    const info512 = [_]u8{ 0x30, 0x51, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x03, 0x05, 0x00, 0x04, 0x40 };
    const info: []const u8 = if (sha512) &info512 else &info256;
    const hlen: usize = if (sha512) 64 else 32;
    var want: [rsa_bytes]u8 = undefined;
    want[0] = 0;
    want[1] = 1;
    const ps = size - 3 - info.len - hlen;
    @memset(want[2 .. 2 + ps], 0xFF);
    want[2 + ps] = 0;
    @memcpy(want[3 + ps ..][0..info.len], info);
    if (sha512) {
        std.crypto.hash.sha2.Sha512.hash(data, want[size - 64 ..][0..64], .{});
    } else std.crypto.hash.sha2.Sha256.hash(data, want[size - 32 ..][0..32], .{});
    return std.mem.eql(u8, got[0..size], want[0..size]);
}

// An Ed25519 key alone (a host key): UnsupportedKey for others
pub fn loadEd25519(path: []const u8, passphrase: ?[]const u8) Error!Ed25519.KeyPair {
    var k = try loadPrivate(path, passphrase);
    defer k.wipe();
    return switch (k) {
        .ed25519 => |kp| kp,
        else => error.UnsupportedKey,
    };
}

// A publickey login's request, signed (RFC 4252, 7): what follows
// its type byte, and the signature to append
pub const Login = struct { request: []const u8, sig: []const u8 };

pub fn loginRequest(k: *const Key, session_id: []const u8, user: []const u8, data_buf: []u8, sig_buf: []u8) Error!Login {
    var blob_buf: [rsa_bytes + 64]u8 = undefined;
    const blob = try k.publicBlob(&blob_buf);
    var d = wire.Writer.init(data_buf);
    try d.string(session_id);
    try d.byte(transport.Msg.userauth_request);
    try d.string(user);
    try d.string("ssh-connection");
    try d.string("publickey");
    try d.boolean(true);
    try d.string(k.algorithm());
    try d.string(blob);
    const sig = try k.sign(d.slice(), sig_buf);
    // what was signed, after the session id and the type byte:
    return .{ .request = d.slice()[4 + session_id.len + 1 ..], .sig = sig };
}

fn parsePrivate(data: []u8, passphrase: ?[]const u8) Error!Key {
    if (!std.mem.startsWith(u8, data, magic)) return error.BadKeyFile;
    var r = wire.Reader.init(data[magic.len..]);
    const cipher = r.string() catch return error.BadKeyFile;
    const kdf = r.string() catch return error.BadKeyFile;
    const kdf_opts = r.string() catch return error.BadKeyFile;
    if ((r.int() catch return error.BadKeyFile) != 1) return error.UnsupportedKey;
    _ = r.string() catch return error.BadKeyFile; // the public key
    const at = magic.len + r.pos + 4;
    const section_len = r.int() catch return error.BadKeyFile;
    if (at + section_len > data.len) return error.BadKeyFile;
    const section = data[at..][0..section_len];
    if (std.mem.eql(u8, cipher, "aes256-ctr") and std.mem.eql(u8, kdf, "bcrypt")) {
        const pass = passphrase orelse return error.NeedPassphrase;
        var o = wire.Reader.init(kdf_opts);
        const salt = o.string() catch return error.BadKeyFile;
        const rounds = o.int() catch return error.BadKeyFile;
        var key_iv: [48]u8 = undefined;
        defer std.crypto.secureZero(u8, &key_iv);
        zc.opensshKdf(pass, salt, &key_iv, rounds) catch return error.BadKeyFile;
        var tmp: [4096]u8 = undefined;
        defer std.crypto.secureZero(u8, &tmp);
        if (section.len > tmp.len) return error.BadKeyFile;
        zc.aes256Ctr(key_iv[0..32], key_iv[32..48], tmp[0..section.len], section) catch return error.BadKeyFile;
        @memcpy(section, tmp[0..section.len]);
    } else if (!std.mem.eql(u8, cipher, "none")) return error.UnsupportedKey;
    var s = wire.Reader.init(section);
    const check1 = s.int() catch return error.BadKeyFile;
    const check2 = s.int() catch return error.BadKeyFile;
    if (check1 != check2) return if (passphrase != null) error.WrongPassphrase else error.BadKeyFile;
    const kind = s.string() catch return error.BadKeyFile;
    if (std.mem.eql(u8, kind, "ssh-rsa")) {
        // n, e, d, iqmp, p, q (the last three not needed to sign):
        const n = s.mpint() catch return error.BadKeyFile;
        const e = s.mpint() catch return error.BadKeyFile;
        const d = s.mpint() catch return error.BadKeyFile;
        if (n.len > rsa_bytes or e.len > 8 or d.len > rsa_bytes or n.len == 0) return error.UnsupportedKey;
        var k: Rsa = .{ .n_len = n.len, .e_len = e.len, .d_len = d.len };
        @memcpy(k.n_buf[0..n.len], n);
        @memcpy(k.e_buf[0..e.len], e);
        @memcpy(k.d_buf[0..d.len], d);
        return .{ .rsa = k };
    }
    if (!std.mem.eql(u8, kind, "ssh-ed25519")) return error.UnsupportedKey;
    const pk = s.string() catch return error.BadKeyFile;
    const sk = s.string() catch return error.BadKeyFile;
    if (pk.len != 32 or sk.len != 64) return error.BadKeyFile;
    const secret = Ed25519.SecretKey.fromBytes(sk[0..64].*) catch return error.BadKeyFile;
    return .{ .ed25519 = Ed25519.KeyPair.fromSecretKey(secret) catch return error.BadKeyFile };
}

// Unencrypted, as ssh-keygen -N "".
pub fn savePrivate(path: []const u8, kp: Ed25519.KeyPair, comment: []const u8) Error!void {
    var blob: [51]u8 = undefined;
    transport.ed25519Blob(kp.public_key.toBytes(), &blob);
    var sec: [512]u8 = undefined;
    defer std.crypto.secureZero(u8, &sec);
    var s = wire.Writer.init(&sec);
    var check: [4]u8 = undefined;
    zdos.randomBytes(&check);
    try s.bytes(&check);
    try s.bytes(&check);
    try s.string("ssh-ed25519");
    try s.string(&kp.public_key.toBytes());
    try s.string(&kp.secret_key.toBytes());
    try s.string(comment[0..@min(comment.len, 200)]);
    var pad: u8 = 1;
    while (s.len % 8 != 0) : (pad += 1) try s.byte(pad);

    var raw: [1024]u8 = undefined;
    defer std.crypto.secureZero(u8, &raw);
    var w = wire.Writer.init(&raw);
    try w.bytes(magic);
    try w.string("none");
    try w.string("none");
    try w.string("");
    try w.int(1);
    try w.string(&blob);
    try w.string(s.slice());

    var text: [1600]u8 = undefined;
    defer std.crypto.secureZero(u8, &text);
    var t = wire.Writer.init(&text);
    try t.bytes(begin_line ++ "\n");
    var enc: [1400]u8 = undefined;
    defer std.crypto.secureZero(u8, &enc);
    const encoded = b64.Encoder.encode(&enc, w.slice());
    var i: usize = 0;
    while (i < encoded.len) : (i += 70) {
        try t.bytes(encoded[i..@min(i + 70, encoded.len)]);
        try t.byte('\n');
    }
    try t.bytes(end_line ++ "\n");
    const f = try zdos.open(path, .write);
    defer f.close();
    try f.writeAll(t.slice());
    // Owner only, where the file system keeps modes:
    zdos.setMode(path, 0o600) catch {};
}

// "ssh-ed25519 AAAA... comment"
pub fn publicLine(pk: [32]u8, comment: []const u8, buf: []u8) []const u8 {
    var blob: [51]u8 = undefined;
    transport.ed25519Blob(pk, &blob);
    var enc: [80]u8 = undefined;
    const encoded = b64.Encoder.encode(&enc, &blob);
    return std.fmt.bufPrint(buf, "ssh-ed25519 {s} {s}", .{ encoded, comment }) catch buf[0..0];
}

// "SHA256:..." as ssh-keygen -l shows it.
pub fn fingerprint(blob: []const u8, buf: *[64]u8) []const u8 {
    var h: [32]u8 = undefined;
    zc.Sha256.hash(blob, &h, .{});
    @memcpy(buf[0..7], "SHA256:");
    const enc = std.base64.standard_no_pad.Encoder.encode(buf[7..], &h);
    return buf[0 .. 7 + enc.len];
}

// Kind and base64 into buf; null if not a key line (options before it allowed).
pub fn lineBlob(line: []const u8, buf: []u8) ?[]const u8 {
    var it = std.mem.tokenizeAny(u8, line, " \t");
    while (it.next()) |word| {
        if (!std.mem.startsWith(u8, word, "ssh-") and !std.mem.startsWith(u8, word, "ecdsa-")) continue;
        const data = it.next() orelse return null;
        const len = b64.Decoder.calcSizeForSlice(data) catch return null;
        if (len > buf.len) return null;
        b64.Decoder.decode(buf[0..len], data) catch return null;
        var r = wire.Reader.init(buf[0..len]);
        const kind = r.string() catch return null;
        if (!std.mem.eql(u8, kind, word)) return null;
        return buf[0..len];
    }
    return null;
}

// authorized_keys
pub fn fileHasKey(path: []const u8, blob: []const u8) bool {
    var text_buf: [16384]u8 = undefined;
    const text = readFile(path, &text_buf) catch return false;
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |line| {
        const l = std.mem.trim(u8, line, " \t");
        if (l.len == 0 or l[0] == '#') continue;
        var b: [600]u8 = undefined;
        const found = lineBlob(l, &b) orelse continue;
        if (std.mem.eql(u8, found, blob)) return true;
    }
    return false;
}

pub const HostCheck = enum { known, unknown, changed };

// "host[:port] keytype base64" lines (OpenSSH's [host]:port too).
pub fn checkKnownHost(path: []const u8, host: []const u8, blob: []const u8) HostCheck {
    var text_buf: [32768]u8 = undefined;
    const text = readFile(path, &text_buf) catch return .unknown;
    var result: HostCheck = .unknown;
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |line| {
        const l = std.mem.trim(u8, line, " \t");
        if (l.len == 0 or l[0] == '#') continue;
        var words = std.mem.tokenizeAny(u8, l, " \t");
        const hosts = words.next() orelse continue;
        if (!hostMatches(hosts, host)) continue;
        var b: [600]u8 = undefined;
        const found = lineBlob(l, &b) orelse continue;
        var fr = wire.Reader.init(found);
        var br = wire.Reader.init(blob);
        const same_kind = std.mem.eql(u8, fr.string() catch "", br.string() catch "x");
        if (std.mem.eql(u8, found, blob)) return .known;
        if (same_kind) result = .changed;
    }
    return result;
}

fn hostMatches(list: []const u8, host: []const u8) bool {
    var it = std.mem.splitScalar(u8, list, ',');
    while (it.next()) |h| {
        if (std.ascii.eqlIgnoreCase(h, host)) return true;
    }
    return false;
}

pub fn addKnownHost(path: []const u8, host: []const u8, blob: []const u8) zdos.Error!void {
    var r = wire.Reader.init(blob);
    const kind = r.string() catch return error.InvalidArgument;
    var enc: [800]u8 = undefined;
    if (b64.Encoder.calcSize(blob.len) > enc.len) return error.InvalidArgument;
    const encoded = b64.Encoder.encode(&enc, blob);
    var line: [1024]u8 = undefined;
    const text = std.fmt.bufPrint(&line, "{s} {s} {s}\n", .{ host, kind, encoded }) catch return error.InvalidArgument;
    const f = zdos.open(path, .update) catch |err| switch (err) {
        error.NotFound => try zdos.open(path, .write),
        else => return err,
    };
    defer f.close();
    try f.seek(try f.size());
    try f.writeAll(text);
}
