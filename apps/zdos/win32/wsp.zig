// WINDOWS' WSPRINTF FORMATTING for Windows' own programs (USER.ZDL's
// wsprintf, SHLWAPI.ZDL's wnsprintf; programs built from source take
// the C library's). Their va_list is a pointer to the arguments, a
// slot each (two for I64 on x86). %[-][#][0][width][.precision]
// [h|l|w|I64|I32|I]type, type c C d i u x X p s S, and %%; max units
// out, the terminator included. A: bytes (UTF-8), W: UTF-16.
const std = @import("std");
const builtin = @import("builtin");

const slot = @sizeOf(usize);

fn Out(comptime T: type) type {
    return struct {
        buf: [*]T,
        n: usize = 0,
        max: usize,

        fn put(o: *@This(), c: T) void {
            if (o.n < o.max - 1) {
                o.buf[o.n] = c;
                o.n += 1;
            }
        }

        // A code point, encoded as the output wants
        fn cp(o: *@This(), c: u21) void {
            if (T == u16) {
                if (c < 0x10000) return o.put(@intCast(c));
                const v = c - 0x10000;
                o.put(@intCast(0xD800 + (v >> 10)));
                o.put(@intCast(0xDC00 + (v & 0x3FF)));
                return;
            }
            var b: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(c, &b) catch return o.put('?');
            for (b[0..n]) |x| o.put(x);
        }
    };
}

const Args = struct {
    p: [*]const u8,

    fn next(a: *Args, comptime T: type) T {
        const v = std.mem.readInt(T, a.p[0..@sizeOf(T)], .little);
        a.p += @max(@sizeOf(T), slot);
        return v;
    }

    fn ptr(a: *Args) usize {
        return a.next(usize);
    }
};

// A string argument's code points: wide (UTF-16) or narrow (UTF-8)
const Str = struct {
    wide: bool,
    p: usize,
    i: usize = 0,

    fn next(s: *Str) ?u21 {
        if (s.wide) {
            const q: [*]const u16 = @ptrFromInt(s.p);
            const c = q[s.i];
            if (c == 0) return null;
            s.i += 1;
            if (c >= 0xD800 and c < 0xDC00 and q[s.i] >= 0xDC00 and q[s.i] < 0xE000) {
                const lo = q[s.i];
                s.i += 1;
                return @intCast(0x10000 + ((@as(u21, c) - 0xD800) << 10) + (lo - 0xDC00));
            }
            return c;
        }
        const q: [*]const u8 = @ptrFromInt(s.p);
        const c = q[s.i];
        if (c == 0) return null;
        const n = std.unicode.utf8ByteSequenceLength(c) catch {
            s.i += 1;
            return c;
        };
        var k: usize = 1;
        while (k < n and q[s.i + k] != 0) k += 1;
        defer s.i += k;
        return std.unicode.utf8Decode(q[s.i .. s.i + k]) catch c;
    }
};

pub fn format(comptime T: type, out: [*]T, max: usize, fmt: [*:0]const T, ap: ?*const anyopaque) i32 {
    if (max == 0) return -1;
    var o: Out(T) = .{ .buf = out, .max = max };
    var a: Args = .{ .p = @ptrCast(ap orelse return 0) };
    const wide_out = T == u16;
    var i: usize = 0;
    while (fmt[i] != 0) {
        const c = fmt[i];
        i += 1;
        if (c != '%') {
            o.put(c);
            continue;
        }
        var left = false;
        var hash = false;
        var zero = false;
        while (true) : (i += 1) switch (fmt[i]) {
            '-' => left = true,
            '#' => hash = true,
            '0' => zero = true,
            else => break,
        };
        var width: usize = 0;
        while (fmt[i] >= '0' and fmt[i] <= '9') : (i += 1) width = width * 10 + (fmt[i] - '0');
        var prec: ?usize = null;
        if (fmt[i] == '.') {
            i += 1;
            var p: usize = 0;
            while (fmt[i] >= '0' and fmt[i] <= '9') : (i += 1) p = p * 10 + (fmt[i] - '0');
            prec = p;
        }
        // size: 0 default, 'h' short / narrow, 'l' long / wide, 64:
        var size: u8 = 0;
        var sixty_four = false;
        switch (fmt[i]) {
            'h' => {
                size = 'h';
                i += 1;
            },
            'l', 'w' => {
                size = 'l';
                i += 1;
            },
            'I' => if (fmt[i + 1] == '6' and fmt[i + 2] == '4') {
                sixty_four = true;
                i += 3;
            } else if (fmt[i + 1] == '3' and fmt[i + 2] == '2') {
                i += 3;
            } else {
                sixty_four = slot == 8;
                i += 1;
            },
            else => {},
        }
        const t = fmt[i];
        if (t == 0) break;
        i += 1;
        switch (t) {
            '%' => o.put('%'),
            'c', 'C', 's', 'S' => {
                // the output's own width unless h / l / the capital:
                const upper = t == 'C' or t == 'S';
                const wide = if (size == 'h') false else if (size == 'l') true else (wide_out != upper);
                var buf: [2]u16 = .{ 0, 0 };
                var s: Str = undefined;
                if (t == 'c' or t == 'C') {
                    const v = a.next(u32);
                    buf[0] = if (wide) @truncate(v) else @as(u8, @truncate(v));
                    s = .{ .wide = true, .p = @intFromPtr(&buf) };
                } else {
                    const p = a.ptr();
                    s = if (p == 0) .{ .wide = false, .p = @intFromPtr("(null)") } else .{ .wide = wide, .p = p };
                }
                // count first, for the padding:
                var count: usize = 0;
                var probe = s;
                while (probe.next()) |_| {
                    if (prec != null and count == prec.?) break;
                    count += 1;
                }
                if (!left) for (count..@max(width, count)) |_| o.put(' ');
                var k: usize = 0;
                while (k < count) : (k += 1) o.cp(s.next().?);
                if (left) for (count..@max(width, count)) |_| o.put(' ');
            },
            'd', 'i', 'u', 'x', 'X', 'p' => {
                const signed = t == 'd' or t == 'i';
                var v: u64 = undefined;
                var neg = false;
                if (t == 'p') {
                    v = a.ptr();
                } else if (sixty_four) {
                    v = a.next(u64);
                } else {
                    const x = a.next(u32);
                    v = if (size == 'h') x & 0xFFFF else x;
                    if (signed) {
                        const sv: i64 = if (size == 'h') @as(i16, @bitCast(@as(u16, @truncate(x)))) else @as(i32, @bitCast(x));
                        neg = sv < 0;
                        v = @abs(sv);
                    }
                }
                if (signed and sixty_four) {
                    const sv: i64 = @bitCast(v);
                    neg = sv < 0;
                    v = @abs(sv);
                }
                const base: u64 = if (t == 'x' or t == 'X' or t == 'p') 16 else 10;
                const digits = if (t == 'x') "0123456789abcdef" else "0123456789ABCDEF";
                var tmp: [24]u8 = undefined;
                var n: usize = 0;
                var x = v;
                while (x != 0 or n == 0) : (x /= base) {
                    tmp[n] = digits[@intCast(x % base)];
                    n += 1;
                }
                if (v == 0 and prec != null and prec.? == 0) n = 0;
                const min_digits = if (t == 'p') slot * 2 else prec orelse 1;
                const zeros = if (min_digits > n) min_digits - n else 0;
                var prefix: []const u8 = "";
                if (neg) prefix = "-" else if (hash and base == 16 and v != 0) prefix = if (t == 'x') "0x" else "0X";
                const body = prefix.len + zeros + n;
                const pad = if (width > body) width - body else 0;
                const zero_pad = zero and !left and prec == null;
                if (!left and !zero_pad) for (0..pad) |_| o.put(' ');
                for (prefix) |ch| o.put(ch);
                if (zero_pad) for (0..pad) |_| o.put('0');
                for (0..zeros) |_| o.put('0');
                while (n > 0) {
                    n -= 1;
                    o.put(tmp[n]);
                }
                if (left) for (0..pad) |_| o.put(' ');
            },
            // an unknown type: shown as it is
            else => o.put(t),
        }
    }
    o.buf[o.n] = 0;
    return @intCast(o.n);
}

// Windows' variadic convention: x86 all on the stack (cdecl, the
// caller pops; the v form is stdcall), x64 the first four in rcx
// rdx r8 r9 with room for them above the return address, ARM64 the
// first eight in x0-x7, RISC-V in a0-a7. An entry for a function with `fixed`
// arguments before the "...": the arguments after them made one
// list in memory, its address the v form's last argument.
pub fn entry(comptime target: []const u8, comptime fixed: u8) []const u8 {
    const call = " " ++ target ++ "\n";
    return switch (builtin.cpu.arch) {
        .x86 => switch (fixed) {
            2 => " leal 12(%esp), %eax\n pushl %eax\n pushl 12(%esp)\n pushl 12(%esp)\n call" ++ call ++ " ret\n",
            3 => " leal 16(%esp), %eax\n pushl %eax\n pushl 16(%esp)\n pushl 16(%esp)\n pushl 16(%esp)\n call" ++ call ++ " ret\n",
            else => @compileError("wsp.entry: 2 or 3 fixed arguments"),
        },
        .x86_64 => switch (fixed) {
            2 => " movq %r8, 24(%rsp)\n movq %r9, 32(%rsp)\n subq $40, %rsp\n leaq 64(%rsp), %r8\n call" ++ call ++ " addq $40, %rsp\n ret\n",
            3 => " movq %r9, 32(%rsp)\n subq $40, %rsp\n leaq 72(%rsp), %r9\n call" ++ call ++ " addq $40, %rsp\n ret\n",
            else => @compileError("wsp.entry: 2 or 3 fixed arguments"),
        },
        .aarch64 => switch (fixed) {
            2 => " stp x29, x30, [sp, #-64]!\n mov x29, sp\n stp x2, x3, [sp, #16]\n stp x4, x5, [sp, #32]\n stp x6, x7, [sp, #48]\n add x2, sp, #16\n bl" ++ call ++ " ldp x29, x30, [sp], #64\n ret\n",
            3 => " stp x29, x30, [sp, #-64]!\n mov x29, sp\n str x3, [sp, #24]\n stp x4, x5, [sp, #32]\n stp x6, x7, [sp, #48]\n add x3, sp, #24\n bl" ++ call ++ " ldp x29, x30, [sp], #64\n ret\n",
            else => @compileError("wsp.entry: 2 or 3 fixed arguments"),
        },
        .riscv64 => switch (fixed) {
            2 => " addi sp, sp, -64\n sd ra, 0(sp)\n sd a2, 16(sp)\n sd a3, 24(sp)\n sd a4, 32(sp)\n sd a5, 40(sp)\n sd a6, 48(sp)\n sd a7, 56(sp)\n addi a2, sp, 16\n call" ++ call ++ " ld ra, 0(sp)\n addi sp, sp, 64\n ret\n",
            3 => " addi sp, sp, -64\n sd ra, 0(sp)\n sd a3, 24(sp)\n sd a4, 32(sp)\n sd a5, 40(sp)\n sd a6, 48(sp)\n sd a7, 56(sp)\n addi a3, sp, 24\n call" ++ call ++ " ld ra, 0(sp)\n addi sp, sp, 64\n ret\n",
            else => @compileError("wsp.entry: 2 or 3 fixed arguments"),
        },
        else => @compileError("wsp.entry: no entry for this CPU"),
    };
}
