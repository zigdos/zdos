// DBGHELP: no symbol files are read (symbols, lines: not found); the
// stack walked from a context (x86_64: the images' unwind data; x86:
// the EBP chain); images' data directories; MSVC's decorated names
// to their qualified names.
const std = @import("std");
const builtin = @import("builtin");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const program = @import("program.zig");
const unwind = @import("unwind.zig");
const teb = @import("teb.zig");
const cc = kern.cc;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const PV = ?*anyopaque;
const CA = ?[*:0]const u8;
const CW = ?[*:0]const u16;

const arch = builtin.cpu.arch;

// THE SESSION: options and the search path, kept

var options: DWORD = 0;
var search: [kern.max_path]u16 = @splat(0);

pub fn SymInitialize(_: HANDLE, path: CA, _: BOOL) callconv(cc) BOOL {
    if (path) |p| _ = zdos.win32.toWide(std.mem.span(p), &search);
    return 1;
}

pub fn SymInitializeW(_: HANDLE, path: CW, _: BOOL) callconv(cc) BOOL {
    return SymSetSearchPathW(0, path);
}

pub fn SymCleanup(_: HANDLE) callconv(cc) BOOL {
    return 1;
}

pub fn SymSetOptions(o: DWORD) callconv(cc) DWORD {
    options = o;
    return options;
}

pub fn SymGetOptions() callconv(cc) DWORD {
    return options;
}

pub fn SymSetSearchPathW(_: HANDLE, path: CW) callconv(cc) BOOL {
    const p = path orelse {
        search[0] = 0;
        return 1;
    };
    const n = @min(zdos.win32.wideLen(p), search.len - 1);
    @memcpy(search[0..n], p[0..n]);
    search[n] = 0;
    return 1;
}

pub fn SymGetSearchPathW(_: HANDLE, out: ?[*]u16, cap: DWORD) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    if (cap == 0) return kern.failWith(E.INSUFFICIENT_BUFFER);
    const n = @min(zdos.win32.wideLen(&search), cap - 1);
    @memcpy(o[0..n], search[0..n]);
    o[n] = 0;
    return 1;
}

pub fn SymRefreshModuleList(_: HANDLE) callconv(cc) BOOL {
    return 1;
}

// SYMBOLS AND LINES: none (no PDB read)

pub fn SymFromAddr(_: HANDLE, _: u64, disp: ?*u64, _: PV) callconv(cc) BOOL {
    if (disp) |d| d.* = 0;
    return kern.failWith(E.MOD_NOT_FOUND);
}

pub fn SymGetSymFromAddr64(_: HANDLE, _: u64, disp: ?*u64, _: PV) callconv(cc) BOOL {
    if (disp) |d| d.* = 0;
    return kern.failWith(E.MOD_NOT_FOUND);
}

pub fn SymGetLineFromAddr64(_: HANDLE, _: u64, disp: ?*DWORD, _: PV) callconv(cc) BOOL {
    if (disp) |d| d.* = 0;
    return kern.failWith(E.MOD_NOT_FOUND);
}

pub fn SymGetModuleInfo64(_: HANDLE, _: u64, _: PV) callconv(cc) BOOL {
    return kern.failWith(E.MOD_NOT_FOUND);
}

// The unwind data of the function at addr (x86_64)
pub fn SymFunctionTableAccess64(_: HANDLE, at: u64) callconv(cc) PV {
    return @constCast(@ptrCast(unwind.RtlLookupFunctionEntry(at, null, null)));
}

pub fn SymGetModuleBase64(_: HANDLE, at: u64) callconv(cc) u64 {
    var base: u64 = 0;
    if (unwind.RtlLookupFunctionEntry(at, &base, null) != null) return base;
    var b: ?*anyopaque = null;
    _ = unwind.RtlPcToFileHeader(@ptrFromInt(@as(usize, @truncate(at))), &b);
    return @intFromPtr(b);
}

// MODULES: the process's, each its path, image base and size

const MODULE_CB = *const fn (CA, u64, u32, PV) callconv(cc) BOOL;

pub fn EnumerateLoadedModules64(_: HANDLE, f: ?MODULE_CB, ctx: PV) callconv(cc) BOOL {
    const call = f orelse return kern.failWith(E.INVALID_PARAMETER);
    var buf: [kern.max_path]u8 = undefined;
    var i: usize = 0;
    while (program.moduleAt(i, &buf)) |m| : (i += 1) {
        const base = if (m.handle == program.program_module) teb.image_base else m.handle;
        var z: [kern.max_path + 1]u8 = undefined;
        @memcpy(z[0..m.path.len], m.path);
        z[m.path.len] = 0;
        if (call(@ptrCast(&z), base, imageSize(base), ctx) == 0) break;
    }
    return 1;
}

fn imageSize(base: usize) u32 {
    const nt: [*]const u8 = @ptrCast(program.ImageNtHeader(@ptrFromInt(base)) orelse return 0);
    return std.mem.readInt(u32, nt[24 + 56 ..][0..4], .little);
}

// A data directory's data (mapped: as loaded; else in the file, by
// the sections' table)
pub fn ImageDirectoryEntryToData(base: PV, mapped: u8, dir: u16, size: ?*u32) callconv(cc) PV {
    if (size) |s| s.* = 0;
    const b: [*]u8 = @ptrCast(base orelse return null);
    const nt: [*]u8 = @ptrCast(program.ImageNtHeader(base) orelse return null);
    const opt = nt + 24;
    const magic = std.mem.readInt(u16, opt[0..2], .little);
    const dirs: usize = if (magic == 0x20B) 112 else 96;
    const count = std.mem.readInt(u32, opt[dirs - 4 ..][0..4], .little);
    if (dir >= count or dir >= 16) return null;
    const rva = std.mem.readInt(u32, opt[dirs + 8 * @as(usize, dir) ..][0..4], .little);
    const len = std.mem.readInt(u32, opt[dirs + 8 * @as(usize, dir) + 4 ..][0..4], .little);
    if (rva == 0) return null;
    if (size) |s| s.* = len;
    if (mapped != 0) return b + rva;
    // the section holding it: its raw data's place in the file:
    const sections = std.mem.readInt(u16, nt[6..8], .little);
    const opt_size = std.mem.readInt(u16, nt[20..22], .little);
    const table = opt + opt_size;
    for (0..sections) |i| {
        const s = table + i * 40;
        const va = std.mem.readInt(u32, s[12..16], .little);
        const vs = std.mem.readInt(u32, s[8..12], .little);
        const raw = std.mem.readInt(u32, s[20..24], .little);
        if (rva >= va and rva < va + @max(vs, std.mem.readInt(u32, s[16..20], .little))) return b + raw + (rva - va);
    }
    return null;
}

// THE STACK: STACKFRAME64's addresses (PC, return, frame, stack) of
// each frame in turn; the first call the context's own frame

const IMAGE_FILE_MACHINE_I386 = 0x14C;
const IMAGE_FILE_MACHINE_AMD64 = 0x8664;

fn addr(frame: [*]u8, at: usize) *align(1) u64 {
    return @ptrCast(frame + at);
}

const pc_at = 0x00;
const return_at = 0x10;
const frame_at = 0x20;
const stack_at = 0x30;
// Reserved[0] (MSVC's place, x86 too): frames walked so far
const walked_at: usize = 0x80;

fn setFlat(frame: [*]u8, at: usize, v: u64) void {
    addr(frame, at).* = v;
    @as(*align(1) u32, @ptrCast(frame + at + 12)).* = 3; // AddrModeFlat
}

pub fn StackWalk64(machine: DWORD, _: HANDLE, _: HANDLE, sf: PV, ctx: PV, _: PV, _: PV, _: PV, _: PV) callconv(cc) BOOL {
    const frame: [*]u8 = @ptrCast(sf orelse return kern.failWith(E.INVALID_PARAMETER));
    const walked = addr(frame, walked_at);
    switch (machine) {
        IMAGE_FILE_MACHINE_AMD64 => {
            if (arch != .x86_64) return kern.failWith(E.INVALID_PARAMETER);
            const c: [*]u8 = @ptrCast(ctx orelse return kern.failWith(E.INVALID_PARAMETER));
            const rip = addr(c, 0xF8);
            const rsp = addr(c, 0x98);
            if (walked.* > 0 and !unwindOnce(c)) return 0;
            if (rip.* == 0 or walked.* > 4096) return 0;
            walked.* += 1;
            setFlat(frame, pc_at, rip.*);
            setFlat(frame, stack_at, rsp.*);
            setFlat(frame, frame_at, addr(c, 0xA0).*);
            // the return address: the next frame's PC:
            var next: [0x4D0]u8 align(16) = undefined;
            @memcpy(&next, c[0..0x4D0]);
            setFlat(frame, return_at, if (unwindOnce(&next)) addr(&next, 0xF8).* else 0);
            return 1;
        },
        IMAGE_FILE_MACHINE_I386 => {
            if (arch != .x86) return kern.failWith(E.INVALID_PARAMETER);
            if (walked.* == 0) {
                // the context's frame (Eip, Ebp, Esp) if not set:
                if (ctx) |cp| if (addr(frame, pc_at).* == 0) {
                    const c: [*]const u8 = @ptrCast(cp);
                    setFlat(frame, pc_at, std.mem.readInt(u32, c[0xB8..0xBC], .little));
                    setFlat(frame, frame_at, std.mem.readInt(u32, c[0xB4..0xB8], .little));
                    setFlat(frame, stack_at, std.mem.readInt(u32, c[0xC4..0xC8], .little));
                };
            } else {
                const ebp: usize = @intCast(addr(frame, frame_at).*);
                if (ebp == 0 or ebp % 4 != 0) return 0;
                const p: [*]const u32 = @ptrFromInt(ebp);
                if (p[1] == 0 or (p[0] != 0 and p[0] <= ebp)) return 0;
                setFlat(frame, pc_at, p[1]);
                setFlat(frame, stack_at, ebp + 8);
                setFlat(frame, frame_at, p[0]);
            }
            if (addr(frame, pc_at).* == 0 or walked.* > 4096) return 0;
            walked.* += 1;
            const ebp: usize = @intCast(addr(frame, frame_at).*);
            const ret: u64 = if (ebp != 0 and ebp % 4 == 0) @as([*]const u32, @ptrFromInt(ebp))[1] else 0;
            setFlat(frame, return_at, ret);
            return 1;
        },
        else => return kern.failWith(E.INVALID_PARAMETER),
    }
}

// One frame up on an AMD64 CONTEXT: by its function's unwind data,
// else a leaf's (the return address at RSP)
fn unwindOnce(c: [*]u8) bool {
    const rip = addr(c, 0xF8);
    const rsp = addr(c, 0x98);
    var base: u64 = 0;
    if (unwind.RtlLookupFunctionEntry(rip.*, &base, null)) |f| {
        var data: ?*anyopaque = null;
        var est: u64 = 0;
        _ = unwind.RtlVirtualUnwind(0, base, rip.*, f, c, &data, &est, null);
    } else {
        if (rsp.* == 0 or rsp.* % 8 != 0) return false;
        rip.* = @as(*const u64, @ptrFromInt(@as(usize, @intCast(rsp.*)))).*;
        rsp.* += 8;
    }
    return rip.* != 0;
}

// DECORATED NAMES: MSVC's ?name@scope@@... as scope::name (the
// signature left out, as UNDNAME_NAME_ONLY); others as they are
pub fn UnDecorateSymbolName(name: CA, out: ?[*]u8, max: DWORD, _: DWORD) callconv(cc) DWORD {
    const s = std.mem.span(name orelse return @intCast(kern.failWith(E.INVALID_PARAMETER)));
    const o = out orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    if (max == 0) return 0;
    var buf: [1024]u8 = undefined;
    const r = undecorate(s, &buf) orelse s;
    const n = @min(r.len, max - 1);
    @memcpy(o[0..n], r[0..n]);
    o[n] = 0;
    return @intCast(n);
}

fn undecorate(s: []const u8, buf: []u8) ?[]const u8 {
    if (s.len < 2 or s[0] != '?') return null;
    var i: usize = 1;
    var special: u8 = 0;
    if (s[1] == '?' and s.len > 2) {
        special = s[2]; // ??0 constructor, ??1 destructor
        i = 3;
    }
    var parts: [16][]const u8 = undefined;
    var n: usize = 0;
    while (i < s.len and n < parts.len) {
        if (s[i] == '@') break; // "@@": the scopes' end
        const end = std.mem.indexOfScalarPos(u8, s, i, '@') orelse return null;
        parts[n] = s[i..end];
        n += 1;
        i = end + 1;
    }
    if (n == 0) return null;
    var w: usize = 0;
    var k: usize = n;
    while (k > 0) {
        k -= 1;
        if (w + parts[k].len + 3 > buf.len) return null;
        @memcpy(buf[w .. w + parts[k].len], parts[k]);
        w += parts[k].len;
        if (k > 0) {
            @memcpy(buf[w .. w + 2], "::");
            w += 2;
        }
    }
    // a special member: its class's name after the scopes:
    if (special == '0' or special == '1') {
        const cls = parts[0];
        if (w + cls.len + 4 > buf.len) return null;
        @memcpy(buf[w .. w + 2], "::");
        w += 2;
        if (special == '1') {
            buf[w] = '~';
            w += 1;
        }
        @memcpy(buf[w .. w + cls.len], cls);
        w += cls.len;
    }
    return buf[0..w];
}
