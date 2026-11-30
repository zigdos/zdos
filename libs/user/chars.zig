// Characters: CharUpper and its family, in win32.zig's case (Latin,
// Greek and Cyrillic letters). A "string" below 0x10000 is one
// character, as Windows has it.
const zdos = @import("zdos");
const w = zdos.win32;
const cc = w.cc;

fn mapW(p: ?[*]u16, comptime f: fn (u16) u16) ?[*]u16 {
    const addr = @intFromPtr(p);
    if (addr < 0x10000) return @ptrFromInt(f(@intCast(addr)));
    const s = p.?;
    var i: usize = 0;
    while (s[i] != 0) : (i += 1) s[i] = f(s[i]);
    return s;
}

fn upperA(c: u8) u8 {
    return if (c >= 'a' and c <= 'z') c - 32 else c;
}

fn lowerA(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

fn mapA(p: ?[*]u8, comptime f: fn (u8) u8) ?[*]u8 {
    const addr = @intFromPtr(p);
    if (addr < 0x10000) return @ptrFromInt(f(@intCast(addr & 0xFF)));
    const s = p.?;
    var i: usize = 0;
    while (s[i] != 0) : (i += 1) s[i] = f(s[i]);
    return s;
}

pub fn CharUpperW(p: ?[*]u16) callconv(cc) ?[*]u16 {
    return mapW(p, w.upper);
}

pub fn CharLowerW(p: ?[*]u16) callconv(cc) ?[*]u16 {
    return mapW(p, w.lower);
}

pub fn CharUpperA(p: ?[*]u8) callconv(cc) ?[*]u8 {
    return mapA(p, upperA);
}

pub fn CharLowerA(p: ?[*]u8) callconv(cc) ?[*]u8 {
    return mapA(p, lowerA);
}

pub fn CharUpperBuffW(p: ?[*]u16, n: u32) callconv(cc) u32 {
    const s = p orelse return 0;
    for (s[0..n]) |*c| c.* = w.upper(c.*);
    return n;
}

pub fn CharLowerBuffW(p: ?[*]u16, n: u32) callconv(cc) u32 {
    const s = p orelse return 0;
    for (s[0..n]) |*c| c.* = w.lower(c.*);
    return n;
}

// The next character (a surrogate pair as one); at the end, the end
pub fn CharNextW(p: ?[*:0]const u16) callconv(cc) ?[*:0]const u16 {
    const s = p orelse return null;
    if (s[0] == 0) return s;
    if (s[0] >= 0xD800 and s[0] < 0xDC00 and s[1] >= 0xDC00 and s[1] < 0xE000) return s + 2;
    return s + 1;
}

pub fn CharPrevW(start: ?[*:0]const u16, p: ?[*:0]const u16) callconv(cc) ?[*:0]const u16 {
    const s = start orelse return null;
    const q = p orelse return null;
    if (@intFromPtr(q) <= @intFromPtr(s)) return s;
    const back = q - 1;
    if (@intFromPtr(back) > @intFromPtr(s) and back[0] >= 0xDC00 and back[0] < 0xE000 and (back - 1)[0] >= 0xD800 and (back - 1)[0] < 0xDC00) return back - 1;
    return back;
}

pub fn IsCharUpperW(c: u16) callconv(cc) w.BOOL {
    return @intFromBool(w.lower(c) != c);
}

pub fn IsCharLowerW(c: u16) callconv(cc) w.BOOL {
    return @intFromBool(w.upper(c) != c);
}

pub fn IsCharAlphaW(c: u16) callconv(cc) w.BOOL {
    return @intFromBool(w.upper(c) != c or w.lower(c) != c or (c >= 0x4E00 and c <= 0x9FFF) or c == 0xDF);
}

pub fn IsCharAlphaNumericW(c: u16) callconv(cc) w.BOOL {
    return @intFromBool(IsCharAlphaW(c) != 0 or (c >= '0' and c <= '9'));
}

pub fn IsCharAlphaNumericA(c: u8) callconv(cc) w.BOOL {
    return IsCharAlphaNumericW(c);
}

pub fn IsCharAlphaA(c: u8) callconv(cc) w.BOOL {
    return IsCharAlphaW(c);
}

pub fn IsCharLowerA(c: u8) callconv(cc) w.BOOL {
    return IsCharLowerW(c);
}

pub fn IsCharUpperA(c: u8) callconv(cc) w.BOOL {
    return IsCharUpperW(c);
}

// "ANSI" is UTF-8: a step is a whole character
pub fn CharNextExA(_: u16, p: ?[*:0]const u8, _: u32) callconv(cc) ?[*:0]const u8 {
    const s = p orelse return null;
    if (s[0] == 0) return s;
    var i: usize = 1;
    while (s[i] & 0xC0 == 0x80) i += 1;
    return s + i;
}

pub fn CharPrevExA(_: u16, start: ?[*:0]const u8, p: ?[*:0]const u8, _: u32) callconv(cc) ?[*:0]const u8 {
    const s = start orelse return null;
    var q = p orelse return null;
    if (@intFromPtr(q) <= @intFromPtr(s)) return s;
    q -= 1;
    while (@intFromPtr(q) > @intFromPtr(s) and q[0] & 0xC0 == 0x80) q -= 1;
    return q;
}

// A: ASCII letters, as CharUpperA's (UTF-8's other bytes stay)
pub fn CharUpperBuffA(p: ?[*]u8, n: u32) callconv(cc) u32 {
    const s = p orelse return 0;
    for (s[0..n]) |*c| c.* = upperA(c.*);
    return n;
}

pub fn CharLowerBuffA(p: ?[*]u8, n: u32) callconv(cc) u32 {
    const s = p orelse return 0;
    for (s[0..n]) |*c| c.* = lowerA(c.*);
    return n;
}
