// VERSION.ZDL's export table (VERSION: files' version information),
// in libs/version/exports.def's order (the library checks it).
const w = @import("win32.zig");
const cc = w.cc;

const B = w.BOOL;
const D = u32;
const P = ?*anyopaque;
const CP = ?*const anyopaque;
const CW = ?[*:0]const u16;
const CA = ?[*:0]const u8;

pub const Api = extern struct {
    slots: usize,

    // VERSION
    GetFileVersionInfoA: *const fn (CA, D, D, P) callconv(cc) B,
    GetFileVersionInfoExW: *const fn (D, CW, D, D, P) callconv(cc) B,
    GetFileVersionInfoSizeA: *const fn (CA, ?*D) callconv(cc) D,
    GetFileVersionInfoSizeExW: *const fn (D, CW, ?*D) callconv(cc) D,
    GetFileVersionInfoSizeW: *const fn (CW, ?*D) callconv(cc) D,
    GetFileVersionInfoW: *const fn (CW, D, D, P) callconv(cc) B,
    VerQueryValueA: *const fn (CP, CA, ?*?*anyopaque, ?*u32) callconv(cc) B,
    VerQueryValueW: *const fn (CP, CW, ?*?*anyopaque, ?*u32) callconv(cc) B,
};
