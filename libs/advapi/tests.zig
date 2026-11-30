// ADVAPI.ZDL's SIDs and security descriptors as an installer or a
// service writes them: well-known accounts, an SDDL string for a
// folder's or a pipe's access, read back
const std = @import("std");
const t = @import("../test_util.zig");
const lib = @import("../advapi.zig").zdos_library;
const W = t.W;

test "SIDs: text, built, compared" {
    t.host();
    var sid: ?*anyopaque = null;
    try t.ok(lib.ConvertStringSidToSidW(W("S-1-5-32-544"), &sid)); // Administrators
    try t.ok(lib.IsValidSid(sid));
    try t.eq(@as(u32, 16), lib.GetLengthSid(sid));
    var built: ?*anyopaque = null;
    const nt = [6]u8{ 0, 0, 0, 0, 0, 5 };
    try t.ok(lib.AllocateAndInitializeSid(&nt, 2, 32, 544, 0, 0, 0, 0, 0, 0, &built));
    try t.ok(lib.EqualSid(sid, built));
    var s: ?[*:0]u16 = null;
    try t.ok(lib.ConvertSidToStringSidW(built, &s));
    try t.eqW("S-1-5-32-544", s.?);
    var other: ?*anyopaque = null;
    try t.ok(lib.ConvertStringSidToSidW(W("WD"), &other)); // Everyone, by its SDDL name
    try t.no(lib.EqualSid(sid, other));
    try t.ok(lib.ConvertSidToStringSidW(other, &s));
    try t.eqW("S-1-1-0", s.?);
}

test "security descriptors: SDDL both ways" {
    t.host();
    var sd: ?*anyopaque = null;
    try t.ok(lib.ConvertStringSecurityDescriptorToSecurityDescriptorW(W("D:(A;;GA;;;BA)(A;;GR;;;WD)"), 1, &sd, null));
    try t.ok(lib.IsValidSecurityDescriptor(sd));
    var present: i32 = 0;
    var dacl: ?*anyopaque = null;
    var defaulted: i32 = 0;
    try t.ok(lib.GetSecurityDescriptorDacl(sd, &present, &dacl, &defaulted));
    try t.ok(present);
    const ace_count = @as(*align(1) const u16, @ptrFromInt(@intFromPtr(dacl.?) + 4)).*;
    try t.eq(@as(u16, 2), ace_count);
    var s: ?[*:0]u16 = null;
    try t.ok(lib.ConvertSecurityDescriptorToStringSecurityDescriptorW(sd, 1, 4, &s, null)); // DACL_SECURITY_INFORMATION
    try t.eqW("D:(A;;GA;;;BA)(A;;GR;;;WD)", s.?);
    try t.no(lib.ConvertStringSecurityDescriptorToSecurityDescriptorW(W("D:(X;;GA;;;BA)"), 1, &sd, null));
}

// CRYPT32, NETAPI32, USERENV as programs use them: a key file's
// Base64 and PEM text, a hex dump, a password kept with DPAPI

const crypt32 = @import("crypt32.zig");
const userenv = @import("userenv.zig");

test "text forms: Base64 lines, PEM headers, hex" {
    t.host();
    var data: [100]u8 = undefined;
    for (&data, 0..) |*b, i| b.* = @intCast(i);
    var n: u32 = 0;
    try t.ok(lib.CryptBinaryToStringA(&data, data.len, 1, null, &n)); // CRYPT_STRING_BASE64
    try t.eq(@as(u32, 64 + 2 + 64 + 2 + 8 + 2 + 1), n);
    var text: [200]u8 = undefined;
    var small: u32 = 10;
    try t.no(lib.CryptBinaryToStringA(&data, data.len, 1, &text, &small));
    try t.ok(lib.CryptBinaryToStringA(&data, data.len, 1, &text, &n));
    try t.eq(@as(u32, 142), n);
    try t.eqA("AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8gISIjJCUmJygpKiss", text[0..60] ++ [_]u8{0});
    try t.ok(std.mem.eql(u8, text[64..66], "\r\n"));
    var back: [100]u8 = undefined;
    var bn: u32 = back.len;
    var skip: u32 = 9;
    var used: u32 = 9;
    try t.ok(lib.CryptStringToBinaryA(&text, n, 1, &back, &bn, &skip, &used));
    try t.eq(@as(u32, 100), bn);
    try t.ok(std.mem.eql(u8, &data, &back));
    // a PEM block, read back by CRYPT_STRING_ANY:
    var pem: [300]u16 = undefined;
    var pn: u32 = pem.len;
    try t.ok(lib.CryptBinaryToStringW(&data, 3, 0, &pem, &pn)); // BASE64HEADER
    try t.eqW("-----BEGIN CERTIFICATE-----\r\nAAEC\r\n-----END CERTIFICATE-----\r\n", &pem);
    bn = back.len;
    try t.ok(lib.CryptStringToBinaryW(&pem, 0, 7, &back, &bn, &skip, &used)); // ANY
    try t.eq(@as(u32, 3), bn);
    try t.eq(@as(u32, 0), used); // as BASE64HEADER
    // no line ends:
    pn = pem.len;
    try t.ok(lib.CryptBinaryToStringW(&data, 3, 1 | 0x40000000, &pem, &pn)); // NOCRLF
    try t.eqW("AAEC", &pem);
    // hex, 16 bytes a line:
    var hex: [200]u8 = undefined;
    var hn: u32 = hex.len;
    try t.ok(lib.CryptBinaryToStringA(&data, 18, 4, &hex, &hn)); // CRYPT_STRING_HEX
    try t.eqA("00 01 02 03 04 05 06 07  08 09 0a 0b 0c 0d 0e 0f\r\n10 11\r\n", &hex);
    bn = back.len;
    try t.ok(lib.CryptStringToBinaryA(&hex, 0, 8, &back, &bn, null, &used)); // HEX_ANY
    try t.eq(@as(u32, 18), bn);
    try t.eq(@as(u8, 0x11), back[17]);
    hn = hex.len;
    try t.ok(lib.CryptBinaryToStringA(&data, 2, 12 | 0x40000000, &hex, &hn)); // HEXRAW
    try t.eqA("0001", &hex);
    bn = back.len;
    try t.no(lib.CryptStringToBinaryA("QUJD*", 0, 1, &back, &bn, null, null));
    bn = 1;
    try t.no(lib.CryptStringToBinaryA("QUJD", 0, 1, &back, &bn, null, null)); // too small
    try t.eq(@as(u32, 3), bn);
}

test "DPAPI: sealed, opened, entropy and changes refused" {
    t.host();
    var key: [32]u8 = undefined;
    for (&key, 0..) |*b, i| b.* = @intCast(i * 7);
    const secret = "the password";
    const desc = std.mem.sliceAsBytes(std.unicode.utf8ToUtf16LeStringLiteral("Mail"));
    var blob: [128]u8 = undefined;
    const n = crypt32.sealedLen(desc.len, secret.len);
    crypt32.seal(key, false, desc, "pepper", secret, @splat(0x5A), blob[0..n]);
    try t.no(std.mem.indexOf(u8, blob[0..n], secret) != null);
    var out: [128]u8 = undefined;
    const got = try crypt32.open(key, blob[0..n], "pepper", &out);
    try t.ok(std.mem.eql(u8, out[0..got.data_len], secret));
    try t.ok(std.mem.eql(u8, got.desc, desc));
    try std.testing.expectError(error.Invalid, crypt32.open(key, blob[0..n], "salt", &out));
    try std.testing.expectError(error.Invalid, crypt32.open(key, blob[0..n], "", &out));
    var other = key;
    other[0] ^= 1;
    try std.testing.expectError(error.Invalid, crypt32.open(other, blob[0..n], "pepper", &out));
    blob[n - 20] ^= 0x80;
    try std.testing.expectError(error.Invalid, crypt32.open(key, blob[0..n], "pepper", &out));
    blob[n - 20] ^= 0x80;
    // the description is authenticated too:
    blob[crypt32.sealedLen(0, 0) - 16] ^= 1;
    try std.testing.expectError(error.Invalid, crypt32.open(key, blob[0..n], "pepper", &out));
}

test "buffers: NetApiBuffer, CryptMem; an environment block" {
    t.host();
    var p: ?*anyopaque = null;
    try t.eq(@as(u32, 0), lib.NetApiBufferAllocate(100, &p));
    var size: u32 = 0;
    try t.eq(@as(u32, 0), lib.NetApiBufferSize(p, &size));
    try t.eq(@as(u32, 100), size);
    try t.eq(@as(u32, 0), lib.NetApiBufferFree(p));
    const m: [*]u8 = @ptrCast(lib.CryptMemAlloc(4).?);
    @memcpy(m[0..4], "abcd");
    const g: [*]u8 = @ptrCast(lib.CryptMemRealloc(m, 64).?);
    try t.ok(std.mem.eql(u8, g[0..4], "abcd"));
    lib.CryptMemFree(g);
    var list = [_][]const u16{
        std.unicode.utf8ToUtf16LeStringLiteral("path=C:\\SYSTEM"),
        std.unicode.utf8ToUtf16LeStringLiteral("=C:=C:\\"),
        std.unicode.utf8ToUtf16LeStringLiteral("HOME=C:\\USERS\\ROOT"),
    };
    const b = userenv.makeBlock(&list).?;
    const want = std.unicode.utf8ToUtf16LeStringLiteral("=C:=C:\\\x00HOME=C:\\USERS\\ROOT\x00path=C:\\SYSTEM\x00\x00");
    try t.ok(std.mem.eql(u16, b[0..want.len], want));
    try t.ok(lib.DestroyEnvironmentBlock(b));
}
