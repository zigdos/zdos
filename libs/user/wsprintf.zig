// WSPRINTF for Windows' own programs (exports.def's P entries:
// programs built from source take the C library's): the formatting
// is zdos.wsp's, wsprintf an entry of its own per CPU. At most 1024
// units out, the terminator included.
const zdos = @import("zdos");
const wsp = zdos.wsp;
const cc = zdos.win32.cc;

const max = 1024;

export fn zdos_user_wvsprintfA(out: [*]u8, fmt: [*:0]const u8, ap: ?*const anyopaque) callconv(cc) i32 {
    return wsp.format(u8, out, max, fmt, ap);
}

export fn zdos_user_wvsprintfW(out: [*]u16, fmt: [*:0]const u16, ap: ?*const anyopaque) callconv(cc) i32 {
    return wsp.format(u16, out, max, fmt, ap);
}

pub const wvsprintfA = zdos_user_wvsprintfA;
pub const wvsprintfW = zdos_user_wvsprintfW;

pub fn wsprintfA() callconv(.naked) void {
    asm volatile (wsp.entry("zdos_user_wvsprintfA", 2));
}

pub fn wsprintfW() callconv(.naked) void {
    asm volatile (wsp.entry("zdos_user_wvsprintfW", 2));
}
