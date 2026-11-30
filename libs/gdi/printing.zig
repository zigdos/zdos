// PRINTING: no printers here, so no printer's DC to start a document
// on (SP_ERROR, as Windows with none); no escapes, no enhanced
// metafiles (they fail, as where Windows can't make one); the
// character sets' code pages and font bits (TranslateCharsetInfo)
const zdos = @import("zdos");
const core = @import("../gdi.zig");
const w = zdos.win32;
const cc = core.cc;
const HDC = w.HDC;
const BOOL = w.BOOL;
const DWORD = w.DWORD;

const SP_ERROR: i32 = -1;
const GDI_ERROR: u32 = 0xFFFFFFFF;

pub fn StartDocW(_: HDC, _: ?*const anyopaque) callconv(cc) i32 {
    return SP_ERROR;
}

pub fn StartDocA(_: HDC, _: ?*const anyopaque) callconv(cc) i32 {
    return SP_ERROR;
}

pub fn EndDoc(_: HDC) callconv(cc) i32 {
    return SP_ERROR;
}

pub fn StartPage(_: HDC) callconv(cc) i32 {
    return SP_ERROR;
}

pub fn EndPage(_: HDC) callconv(cc) i32 {
    return SP_ERROR;
}

pub fn AbortDoc(_: HDC) callconv(cc) i32 {
    return SP_ERROR;
}

// Not supported: QUERYESCSUPPORT and the rest
pub fn Escape(_: HDC, _: i32, _: i32, _: ?*const anyopaque, _: ?*anyopaque) callconv(cc) i32 {
    return 0;
}

pub fn ExtEscape(_: HDC, _: i32, _: i32, _: ?*const anyopaque, _: i32, _: ?*anyopaque) callconv(cc) i32 {
    return 0;
}

pub fn SetAbortProc(_: HDC, _: ?*const anyopaque) callconv(cc) i32 {
    return SP_ERROR;
}

// ENHANCED METAFILES: none made, none read (the old ones: LEGACY.ZDL)

pub fn CreateEnhMetaFileA(_: HDC, _: ?[*:0]const u8, _: ?*const w.RECT, _: ?[*:0]const u8) callconv(cc) HDC {
    return 0;
}

pub fn CreateEnhMetaFileW(_: HDC, _: ?[*:0]const u16, _: ?*const w.RECT, _: ?[*:0]const u16) callconv(cc) HDC {
    return 0;
}

pub fn CloseEnhMetaFile(_: HDC) callconv(cc) w.HGDIOBJ {
    return 0;
}

pub fn DeleteEnhMetaFile(_: w.HGDIOBJ) callconv(cc) BOOL {
    return 0;
}

pub fn PlayEnhMetaFile(_: HDC, _: w.HGDIOBJ, _: ?*const w.RECT) callconv(cc) BOOL {
    return 0;
}

pub fn GetEnhMetaFileBits(_: w.HGDIOBJ, _: u32, _: ?*anyopaque) callconv(cc) u32 {
    return 0;
}

pub fn SetEnhMetaFileBits(_: u32, _: ?*const anyopaque) callconv(cc) w.HGDIOBJ {
    return 0;
}

pub fn CopyEnhMetaFileA(_: w.HGDIOBJ, _: ?[*:0]const u8) callconv(cc) w.HGDIOBJ {
    return 0;
}

pub fn CopyEnhMetaFileW(_: w.HGDIOBJ, _: ?[*:0]const u16) callconv(cc) w.HGDIOBJ {
    return 0;
}

pub fn GetEnhMetaFileHeader(_: w.HGDIOBJ, _: u32, _: ?*anyopaque) callconv(cc) u32 {
    return 0;
}

pub fn EnumEnhMetaFile(_: HDC, _: w.HGDIOBJ, _: ?*const anyopaque, _: ?*anyopaque, _: ?*const w.RECT) callconv(cc) BOOL {
    return 0;
}

pub fn SetWinMetaFileBits(_: u32, _: ?*const anyopaque, _: HDC, _: ?*const anyopaque) callconv(cc) w.HGDIOBJ {
    return 0;
}

pub fn GetWinMetaFileBits(_: w.HGDIOBJ, _: u32, _: ?*anyopaque, _: i32, _: HDC) callconv(cc) u32 {
    return 0;
}

pub fn GetEnhMetaFilePaletteEntries(_: w.HGDIOBJ, _: u32, _: ?*anyopaque) callconv(cc) u32 {
    return GDI_ERROR;
}

pub fn GetEnhMetaFileA(_: ?[*:0]const u8) callconv(cc) w.HGDIOBJ {
    return 0;
}

pub fn GetEnhMetaFileW(_: ?[*:0]const u16) callconv(cc) w.HGDIOBJ {
    return 0;
}

pub fn GetEnhMetaFileDescriptionA(_: w.HGDIOBJ, _: u32, _: ?[*]u8) callconv(cc) u32 {
    return GDI_ERROR;
}

pub fn GetEnhMetaFileDescriptionW(_: w.HGDIOBJ, _: u32, _: ?[*]u16) callconv(cc) u32 {
    return GDI_ERROR;
}

// CHARACTER SETS: charset, its code page, its FONTSIGNATURE bit

const Charset = struct { set: u8, cp: u16, bit: u5 };
const charsets = [_]Charset{
    .{ .set = 0, .cp = 1252, .bit = 0 }, // ANSI
    .{ .set = 238, .cp = 1250, .bit = 1 }, // EASTEUROPE
    .{ .set = 204, .cp = 1251, .bit = 2 }, // RUSSIAN
    .{ .set = 161, .cp = 1253, .bit = 3 }, // GREEK
    .{ .set = 162, .cp = 1254, .bit = 4 }, // TURKISH
    .{ .set = 177, .cp = 1255, .bit = 5 }, // HEBREW
    .{ .set = 178, .cp = 1256, .bit = 6 }, // ARABIC
    .{ .set = 186, .cp = 1257, .bit = 7 }, // BALTIC
    .{ .set = 163, .cp = 1258, .bit = 8 }, // VIETNAMESE
    .{ .set = 222, .cp = 874, .bit = 16 }, // THAI
    .{ .set = 128, .cp = 932, .bit = 17 }, // SHIFTJIS
    .{ .set = 134, .cp = 936, .bit = 18 }, // GB2312
    .{ .set = 129, .cp = 949, .bit = 19 }, // HANGUL
    .{ .set = 136, .cp = 950, .bit = 20 }, // CHINESEBIG5
    .{ .set = 130, .cp = 1361, .bit = 21 }, // JOHAB
    .{ .set = 2, .cp = 42, .bit = 31 }, // SYMBOL
};

const CHARSETINFO = zdos.gdi_api.CHARSETINFO;

// from: TCI_SRCCHARSET 1 (the set as the pointer's value), TCI_SRCCODEPAGE
// 2 (likewise), TCI_SRCFONTSIG 3 (fsCsb[0]'s bits, pointed to)
pub fn TranslateCharsetInfo(src: ?*DWORD, out: ?*CHARSETINFO, from: DWORD) callconv(cc) BOOL {
    const o = out orelse return 0;
    const v: usize = @intFromPtr(src);
    for (charsets) |c| {
        const hit = switch (from) {
            1 => v == c.set,
            2 => v == c.cp,
            3 => if (src) |p| p.* & (@as(DWORD, 1) << c.bit) != 0 else false,
            else => return 0,
        };
        if (!hit) continue;
        o.* = .{ .ciCharset = c.set, .ciACP = c.cp, .fsUsb = @splat(0), .fsCsb = .{ @as(DWORD, 1) << c.bit, 0 } };
        return 1;
    }
    return 0;
}

// THE SPOOLER (winspool's): no printers, so none to open, list or
// set up; the errors Windows gives with none installed

var kernel: ?*const zdos.kernel_api.Api = null;

fn lastError(code: u32) void {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch null;
    if (kernel) |k| k.SetLastError(code);
}

const ERROR_INVALID_HANDLE = 6;
const ERROR_FILE_NOT_FOUND = 2;
const ERROR_INVALID_PRINTER_NAME = 1801;
const ERROR_UNKNOWN_PORT = 1796;

fn noPrinter(out: ?*usize) BOOL {
    if (out) |h| h.* = 0;
    lastError(ERROR_INVALID_PRINTER_NAME);
    return 0;
}

pub fn OpenPrinterW(_: ?[*:0]const u16, out: ?*usize, _: ?*const anyopaque) callconv(cc) BOOL {
    return noPrinter(out);
}

pub fn OpenPrinterA(_: ?[*:0]const u8, out: ?*usize, _: ?*const anyopaque) callconv(cc) BOOL {
    return noPrinter(out);
}

pub fn ClosePrinter(_: usize) callconv(cc) BOOL {
    lastError(ERROR_INVALID_HANDLE);
    return 0;
}

pub fn GetPrinterW(_: usize, _: DWORD, _: ?*u8, _: DWORD, need: ?*DWORD) callconv(cc) BOOL {
    if (need) |n| n.* = 0;
    lastError(ERROR_INVALID_HANDLE);
    return 0;
}

pub fn GetPrinterA(h: usize, level: DWORD, buf: ?*u8, size: DWORD, need: ?*DWORD) callconv(cc) BOOL {
    return GetPrinterW(h, level, buf, size, need);
}

// A negative answer: no such printer
pub fn DocumentPropertiesW(_: usize, _: usize, _: ?[*:0]const u16, _: ?*anyopaque, _: ?*const anyopaque, _: DWORD) callconv(cc) i32 {
    lastError(ERROR_INVALID_PRINTER_NAME);
    return -1;
}

pub fn DocumentPropertiesA(_: usize, _: usize, _: ?[*:0]const u8, _: ?*anyopaque, _: ?*const anyopaque, _: DWORD) callconv(cc) i32 {
    lastError(ERROR_INVALID_PRINTER_NAME);
    return -1;
}

pub fn SetPortW(_: ?[*:0]const u16, _: ?[*:0]const u16, _: DWORD, _: ?*const anyopaque) callconv(cc) BOOL {
    lastError(ERROR_UNKNOWN_PORT);
    return 0;
}

pub fn SetPortA(_: ?[*:0]const u8, _: ?[*:0]const u8, _: DWORD, _: ?*const anyopaque) callconv(cc) BOOL {
    lastError(ERROR_UNKNOWN_PORT);
    return 0;
}

// An empty list: TRUE, nothing needed, none returned
pub fn EnumPrintersW(_: DWORD, _: ?[*:0]const u16, _: DWORD, _: ?*u8, _: DWORD, need: ?*DWORD, got: ?*DWORD) callconv(cc) BOOL {
    if (need) |n| n.* = 0;
    if (got) |g| g.* = 0;
    return 1;
}

pub fn EnumPrintersA(flags: DWORD, name: ?[*:0]const u8, level: DWORD, buf: ?*u8, size: DWORD, need: ?*DWORD, got: ?*DWORD) callconv(cc) BOOL {
    _ = name;
    return EnumPrintersW(flags, null, level, buf, size, need, got);
}

pub fn GetDefaultPrinterW(_: ?[*]u16, size: ?*DWORD) callconv(cc) BOOL {
    if (size) |s| s.* = 0;
    lastError(ERROR_FILE_NOT_FOUND);
    return 0;
}

pub fn GetDefaultPrinterA(_: ?[*]u8, size: ?*DWORD) callconv(cc) BOOL {
    if (size) |s| s.* = 0;
    lastError(ERROR_FILE_NOT_FOUND);
    return 0;
}

pub fn DeviceCapabilitiesW(_: ?[*:0]const u16, _: ?[*:0]const u16, _: u16, _: ?[*]u16, _: ?*const anyopaque) callconv(cc) i32 {
    lastError(ERROR_INVALID_PRINTER_NAME);
    return -1;
}

pub fn DeviceCapabilitiesA(_: ?[*:0]const u8, _: ?[*:0]const u8, _: u16, _: ?[*]u8, _: ?*const anyopaque) callconv(cc) i32 {
    lastError(ERROR_INVALID_PRINTER_NAME);
    return -1;
}
