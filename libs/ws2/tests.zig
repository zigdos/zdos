// WS2.ZDL's addresses as network programs handle them: a settings
// file's IPv4 and IPv6 addresses parsed and shown, ports in network
// order
const std = @import("std");
const t = @import("../test_util.zig");
const lib = @import("../ws2.zig").zdos_library;
const W = t.W;

test "addresses: IPv4 and IPv6, both ways" {
    t.host();
    var a4: [4]u8 = undefined;
    try t.eq(@as(i32, 1), lib.inet_pton(2, "192.168.1.20", &a4));
    try t.eq([4]u8{ 192, 168, 1, 20 }, a4);
    try t.eq(@as(i32, 0), lib.inet_pton(2, "192.168.1", &a4));
    var a6: [16]u8 = undefined;
    try t.eq(@as(i32, 1), lib.inet_pton(23, "2001:db8::1", &a6)); // AF_INET6
    try t.eq(@as(u8, 0x20), a6[0]);
    try t.eq(@as(u8, 1), a6[15]);
    var s: [64]u8 = undefined;
    try t.ok(lib.inet_ntop(23, &a6, &s, 64) != null);
    try t.eqA("2001:db8::1", &s);
    try t.eq(@as(i32, 1), lib.InetPtonW(23, W("::1"), &a6));
    var ws: [64]u16 = undefined;
    try t.ok(lib.InetNtopW(23, &a6, &ws, 64) != null);
    try t.eqW("::1", &ws);
    try t.eq(@as(i32, 1), lib.inet_pton(23, "::ffff:10.1.2.3", &a6)); // a mapped IPv4
    try t.eq(@as(u8, 0xFF), a6[11]);
    try t.eq(@as(u8, 3), a6[15]);
    try t.eq(@as(i32, 0), lib.inet_pton(23, "1:::2", &a6));
    try t.eq(@as(i32, 0), lib.inet_pton(23, "1:2:3:4:5:6:7:8:9", &a6));
    try t.ok(lib.inet_ntop(2, &a4, &s, 64) != null);
    try t.eqA("192.168.1.20", &s);
}

test "addresses: old calls, byte order" {
    t.host();
    try t.eq(std.mem.nativeToBig(u32, 0x0A000001), lib.inet_addr("10.0.0.1"));
    try t.eq(@as(u32, 0xFFFFFFFF), lib.inet_addr("10.0.0.256")); // INADDR_NONE
    try t.eq(@as(u16, 0x3412), lib.htons(0x1234));
    try t.eq(@as(u32, 0x78563412), lib.htonl(0x12345678));
    try t.eq(@as(u16, 0x1234), lib.ntohs(lib.htons(0x1234)));
}
