// WNSPRINTF for Windows' own programs (exports.def's P entries:
// programs built from source take the C library's): zdos.wsp's
// formatting, at most size units with the terminator (-1 for a
// size under 1); wnsprintf an entry of its own per CPU.
const zdos = @import("zdos");
const wsp = zdos.wsp;
const cc = zdos.win32.cc;

export fn zdos_shlwapi_wvnsprintfA(out: [*]u8, size: i32, fmt: [*:0]const u8, ap: ?*const anyopaque) callconv(cc) i32 {
    if (size <= 0) return -1;
    return wsp.format(u8, out, @intCast(size), fmt, ap);
}

export fn zdos_shlwapi_wvnsprintfW(out: [*]u16, size: i32, fmt: [*:0]const u16, ap: ?*const anyopaque) callconv(cc) i32 {
    if (size <= 0) return -1;
    return wsp.format(u16, out, @intCast(size), fmt, ap);
}

pub const wvnsprintfA = zdos_shlwapi_wvnsprintfA;
pub const wvnsprintfW = zdos_shlwapi_wvnsprintfW;

pub fn wnsprintfA() callconv(.naked) void {
    asm volatile (wsp.entry("zdos_shlwapi_wvnsprintfA", 3));
}

pub fn wnsprintfW() callconv(.naked) void {
    asm volatile (wsp.entry("zdos_shlwapi_wvnsprintfW", 3));
}
