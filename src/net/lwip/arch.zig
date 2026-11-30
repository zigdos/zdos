// Support for different processor and compiler architectures
// (lwIP's compiler and platform settings for the ZDOS kernel, freestanding;
// what lwIP uses of string.h and stdlib.h: the mem* functions come with the
// compiler's runtime, the str* ones are here, and atoi (netif_find))
const std = @import("std");
const opt_z = @import("opt.zig");
const net = @import("../net.zig");

// Calculate memory size for an aligned buffer - returns the next highest
// multiple of MEM_ALIGNMENT (e.g. LWIP_MEM_ALIGN_SIZE(3) and
// LWIP_MEM_ALIGN_SIZE(4) will both yield 4 for MEM_ALIGNMENT == 4).
pub fn LWIP_MEM_ALIGN_SIZE(size: usize) usize {
    return (size + opt_z.MEM_ALIGNMENT - 1) & ~@as(usize, opt_z.MEM_ALIGNMENT - 1);
}

// Align a memory pointer to the alignment defined by MEM_ALIGNMENT
// so that ADDR % MEM_ALIGNMENT == 0
pub fn LWIP_MEM_ALIGN(addr: anytype) @TypeOf(addr) {
    return @ptrFromInt(LWIP_MEM_ALIGN_SIZE(@intFromPtr(addr)));
}

// Platform specific assertion handling.
pub fn LWIP_ASSERT(message: []const u8, assertion: bool, src: std.builtin.SourceLocation) void {
    if (!assertion) net.assertFailed(message, src);
}

// Define random number generator function of your system
pub fn LWIP_RAND() u32 {
    return net.random();
}

// Platform specific assertion handling, for LWIP_ERROR: true if the
// expression failed (the caller then runs its handler)
pub fn LWIP_ERROR(message: []const u8, expression: bool, src: std.builtin.SourceLocation) bool {
    if (!expression) {
        net.assertFailed(message, src);
        return true;
    }
    return false;
}

// Returns the current time in milliseconds
pub fn sys_now() u32 {
    return net.millis32();
}

pub fn memcpy(dst: anytype, src: anytype, n: usize) void {
    @memcpy(@as([*]u8, @ptrCast(dst))[0..n], @as([*]const u8, @ptrCast(src))[0..n]);
}

pub const MEMCPY = memcpy;
pub const SMEMCPY = memcpy;

pub fn memmove(dst: anytype, src: anytype, n: usize) void {
    const d = @as([*]u8, @ptrCast(dst))[0..n];
    const s = @as([*]const u8, @ptrCast(src))[0..n];
    if (@intFromPtr(d.ptr) <= @intFromPtr(s.ptr)) {
        std.mem.copyForwards(u8, d, s);
    } else {
        std.mem.copyBackwards(u8, d, s);
    }
}

pub fn memset(dst: anytype, c: u8, n: usize) void {
    @memset(@as([*]u8, @ptrCast(dst))[0..n], c);
}

pub fn memcmp(a: anytype, b: anytype, n: usize) i32 {
    const pa = @as([*]const u8, @ptrCast(a));
    const pb = @as([*]const u8, @ptrCast(b));
    for (0..n) |i| {
        if (pa[i] != pb[i]) return @as(i32, pa[i]) - @as(i32, pb[i]);
    }
    return 0;
}

pub fn strlen(s: [*:0]const u8) usize {
    var n: usize = 0;
    while (s[n] != 0) n += 1;
    return n;
}

pub fn strncmp(a: [*:0]const u8, b: [*:0]const u8, n: usize) i32 {
    for (0..n) |i| {
        if (a[i] != b[i] or a[i] == 0) return @as(i32, a[i]) - @as(i32, b[i]);
    }
    return 0;
}

pub fn strcmp(a: [*:0]const u8, b: [*:0]const u8) i32 {
    return strncmp(a, b, std.math.maxInt(usize));
}

pub fn atoi(s_: [*:0]const u8) i32 {
    var s = s_;
    var n: i32 = 0;
    while (s[0] >= '0' and s[0] <= '9') {
        n = n * 10 + (s[0] - '0');
        s += 1;
    }
    return n;
}
