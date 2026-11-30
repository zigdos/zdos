// Common functions used throughout the stack.
//
// These are reference implementations of the byte swapping functions.
// Again with the aim of being simple, correct and fully portable.
// Byte swapping is the second thing you would want to optimize.
//
// Note lwip_ntohs() and lwip_ntohl() are merely references to the htonx counterparts.
//
// lwIP provides default implementations for non-standard functions.
const std = @import("std");
const arch_z = @import("../arch.zig");

// Create u32_t value from bytes
pub fn LWIP_MAKEU32(a: u32, b: u32, c: u32, d: u32) u32 {
    return ((a & 0xff) << 24) | ((b & 0xff) << 16) | ((c & 0xff) << 8) | (d & 0xff);
}

// These should be calculated at compile time and are used
// with compile-time constants only (so that there is no little-endian
// overhead at runtime).
pub fn PP_HTONS(x: u16) u16 {
    return std.mem.nativeToBig(u16, x);
}
pub const PP_NTOHS = PP_HTONS;
pub fn PP_HTONL(x: u32) u32 {
    return std.mem.nativeToBig(u32, x);
}
pub const PP_NTOHL = PP_HTONL;

// Convert an u16_t from host- to network byte order.
//
// @param n u16_t in host byte order
// @return n in network byte order
pub fn lwip_htons(n: u16) u16 {
    return PP_HTONS(n);
}
pub const lwip_ntohs = lwip_htons;

// Convert an u32_t from host- to network byte order.
//
// @param n u32_t in host byte order
// @return n in network byte order
pub fn lwip_htonl(n: u32) u32 {
    return PP_HTONL(n);
}
pub const lwip_ntohl = lwip_htonl;

// lwIP default implementation for strnstr() non-standard function.
pub fn lwip_strnstr(buffer: [*:0]const u8, token: [*:0]const u8, n: usize) ?[*:0]const u8 {
    const tokenlen = arch_z.strlen(token);
    if (tokenlen == 0) {
        return buffer;
    }
    var p = buffer;
    while (p[0] != 0 and (@intFromPtr(p) + tokenlen <= @intFromPtr(buffer) + n)) : (p += 1) {
        if ((p[0] == token[0]) and (arch_z.strncmp(p, token, tokenlen) == 0)) {
            return p;
        }
    }
    return null;
}

// lwIP default implementation for stricmp() non-standard function.
pub fn lwip_stricmp(str1_: [*:0]const u8, str2_: [*:0]const u8) i32 {
    var str1 = str1_;
    var str2 = str2_;
    while (true) {
        const c1 = str1[0];
        const c2 = str2[0];
        str1 += 1;
        str2 += 1;
        if (c1 != c2) {
            const c1_upc = c1 | 0x20;
            if ((c1_upc >= 'a') and (c1_upc <= 'z')) {
                // characters are not equal an one is in the alphabet range:
                // downcase both chars and check again
                const c2_upc = c2 | 0x20;
                if (c1_upc != c2_upc) {
                    // still not equal
                    // don't care for < or >
                    return 1;
                }
            } else {
                // characters are not equal but none is in the alphabet range
                return 1;
            }
        }
        if (c1 == 0) break;
    }
    return 0;
}

// lwIP default implementation for strnicmp() non-standard function.
pub fn lwip_strnicmp(str1_: [*]const u8, str2_: [*]const u8, len_: usize) i32 {
    var str1 = str1_;
    var str2 = str2_;
    var len = len_;
    while (true) {
        const c1 = str1[0];
        const c2 = str2[0];
        str1 += 1;
        str2 += 1;
        if (c1 != c2) {
            const c1_upc = c1 | 0x20;
            if ((c1_upc >= 'a') and (c1_upc <= 'z')) {
                // characters are not equal an one is in the alphabet range:
                // downcase both chars and check again
                const c2_upc = c2 | 0x20;
                if (c1_upc != c2_upc) {
                    // still not equal
                    // don't care for < or >
                    return 1;
                }
            } else {
                // characters are not equal but none is in the alphabet range
                return 1;
            }
        }
        const more = len != 0;
        len -%= 1;
        if (!(more and c1 != 0)) break;
    }
    return 0;
}

// lwIP default implementation for itoa() non-standard function.
pub fn lwip_itoa(result: [*]u8, bufsize: usize, number_: i32) void {
    const base: i32 = 10;
    var number = number_;
    var ptr: isize = 0;
    var ptr1: isize = 0;
    var tmp_value: i32 = undefined;
    _ = bufsize;

    while (true) {
        tmp_value = number;
        number = @divTrunc(number, base);
        result[@intCast(ptr)] = "zyxwvutsrqponmlkjihgfedcba9876543210123456789abcdefghijklmnopqrstuvwxyz"[@intCast(35 + (tmp_value - number * base))];
        ptr += 1;
        if (number == 0) break;
    }

    // Apply negative sign
    if (tmp_value < 0) {
        result[@intCast(ptr)] = '-';
        ptr += 1;
    }
    result[@intCast(ptr)] = 0;
    ptr -= 1;
    while (ptr1 < ptr) {
        const tmp_char = result[@intCast(ptr)];
        result[@intCast(ptr)] = result[@intCast(ptr1)];
        ptr -= 1;
        result[@intCast(ptr1)] = tmp_char;
        ptr1 += 1;
    }
}
