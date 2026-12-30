// THE PROGRAM AND THE SYSTEM: modules (Windows' DLL names as ZDOS's
// libraries, functions found through the names in them),
// the command line, variables, system information, the version,
// exceptions without SEH, atoms
const std = @import("std");
const builtin = @import("builtin");
const zdos = @import("zdos");
const abi = @import("abi");
const kern = @import("../kernel.zig");
const memory = @import("memory.zig");
const files = @import("files.zig");
const threads = @import("threads.zig");
const ordinals = @import("ordinals.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const UINT = k.UINT;
const CW = ?[*:0]const u16;
const CA = ?[*:0]const u8;

// MODULES: the program is 1 (its hInstance); a library's handle is a
// header of Windows' kind (PE) without tables, for programs that read a
// module's headers (its imports: none), its export table kept apart

pub const program_module: HANDLE = 1;

// Windows DLL names served by ZDOS libraries (the function names are
// in the libraries: zdos.named)
const Known = struct { dll: []const u8, zdl: []const u8 };
const known = [_]Known{
    .{ .dll = "KERNEL32", .zdl = "KERNEL" },
    .{ .dll = "KERNELBASE", .zdl = "KERNEL" },
    .{ .dll = "NTDLL", .zdl = "KERNEL" },
    .{ .dll = "USER32", .zdl = "USER" },
    .{ .dll = "GDI32", .zdl = "GDI" },
    .{ .dll = "WINSPOOL", .zdl = "GDI" },
    .{ .dll = "GDIPLUS", .zdl = "GDIPLUS" },
    .{ .dll = "COMCTL32", .zdl = "COMCTL" },
    .{ .dll = "OLE32", .zdl = "OLE" },
    .{ .dll = "OLEAUT32", .zdl = "OLEAUT" },
    .{ .dll = "COMBASE", .zdl = "OLE" },
    .{ .dll = "RPCRT4", .zdl = "OLE" },
    .{ .dll = "OLEACC", .zdl = "OLE" },
    .{ .dll = "ADVAPI32", .zdl = "ADVAPI" },
    .{ .dll = "SHELL32", .zdl = "SHELL" },
    .{ .dll = "MPR", .zdl = "SHELL" },
    .{ .dll = "HHCTRL", .zdl = "SHELL" },
    .{ .dll = "COMDLG32", .zdl = "COMDLG" },
    .{ .dll = "UXTHEME", .zdl = "UXTHEME" },
    .{ .dll = "VERSION", .zdl = "VERSION" },
    .{ .dll = "SHLWAPI", .zdl = "SHLWAPI" },
    .{ .dll = "WINMM", .zdl = "WINMM" },
    .{ .dll = "WS2_32", .zdl = "WS2" },
    .{ .dll = "WSOCK32", .zdl = "WS2" },
    .{ .dll = "IPHLPAPI", .zdl = "WS2" },
    .{ .dll = "DNSAPI", .zdl = "WS2" },
    .{ .dll = "IMM32", .zdl = "USER" },
    .{ .dll = "MSFTEDIT", .zdl = "USER" },
    .{ .dll = "RICHED20", .zdl = "USER" },
    .{ .dll = "RICHED32", .zdl = "USER" },
    .{ .dll = "DWMAPI", .zdl = "UXTHEME" },
    .{ .dll = "SHCORE", .zdl = "SHLWAPI" },
    .{ .dll = "MSIMG32", .zdl = "GDI" },
    .{ .dll = "USP10", .zdl = "GDI" },
    .{ .dll = "BCRYPT", .zdl = "ADVAPI" },
    .{ .dll = "USERENV", .zdl = "ADVAPI" },
    .{ .dll = "WTSAPI32", .zdl = "ADVAPI" },
    .{ .dll = "NETAPI32", .zdl = "ADVAPI" },
    .{ .dll = "CRYPT32", .zdl = "ADVAPI" },
    .{ .dll = "DBGHELP", .zdl = "KERNEL" },
    .{ .dll = "WININET", .zdl = "WININET" },
    .{ .dll = "AVRT", .zdl = "KERNEL" },
    .{ .dll = "TAPI32", .zdl = "LEGACY" },
    .{ .dll = "SECHOST", .zdl = "ADVAPI" },
    .{ .dll = "MSWSOCK", .zdl = "WS2" },
    .{ .dll = "MSACM32", .zdl = "WINMM" },
    .{ .dll = "DINPUT8", .zdl = "DINPUT" },
    .{ .dll = "DINPUT", .zdl = "DINPUT" },
    .{ .dll = "XINPUT1_4", .zdl = "XINPUT" },
    .{ .dll = "XINPUT1_3", .zdl = "XINPUT" },
    .{ .dll = "XINPUT1_2", .zdl = "XINPUT" },
    .{ .dll = "XINPUT1_1", .zdl = "XINPUT" },
    .{ .dll = "XINPUT9_1_0", .zdl = "XINPUT" },
    .{ .dll = "DSOUND", .zdl = "DSOUND" },
    .{ .dll = "DDRAW", .zdl = "DDRAW" },
    .{ .dll = "OPENGL32", .zdl = "OPENGL" },
};

// A library loaded: its table and its names sorted (slot numbers)
const Module = struct { name: [16]u8, name_len: usize, table: HANDLE, index: []const Entry, handle: HANDLE };
const Entry = struct { name: []const u8, slot: u32 };

// A library's handle: "MZ", the PE header at 0x40, no sections,
// every data directory empty (0: its tables at the handle, read as
// ending at once)
fn peHeader() ?HANDLE {
    const p = a.alignedAlloc(u8, 16, 512) catch return null;
    @memset(p, 0);
    p[0] = 'M';
    p[1] = 'Z';
    std.mem.writeInt(u32, p[0x3C..][0..4], 0x40, .little);
    @memcpy(p[0x40..0x44], "PE\x00\x00");
    const wide = @sizeOf(usize) == 8;
    const machine: u16 = switch (builtin.cpu.arch) {
        .x86_64 => 0x8664,
        .aarch64 => 0xAA64,
        .riscv64 => 0x5064,
        else => 0x14C,
    };
    std.mem.writeInt(u16, p[0x44..][0..2], machine, .little);
    // SizeOfOptionalHeader:
    std.mem.writeInt(u16, p[0x54..][0..2], if (wide) 240 else 224, .little);
    // a DLL, executable:
    std.mem.writeInt(u16, p[0x56..][0..2], 0x2002, .little);
    // PE32+, PE32:
    std.mem.writeInt(u16, p[0x58..][0..2], if (wide) 0x20B else 0x10B, .little);
    // NumberOfRvaAndSizes:
    std.mem.writeInt(u32, p[0x58 + (if (wide) @as(usize, 108) else 92) ..][0..4], 16, .little);
    return @intFromPtr(p.ptr);
}

var lock: kern.Lock = .{};
var modules: std.ArrayListUnmanaged(Module) = .empty;

// "C:\x\User32.dll" as USER32, then as the ZDOS name (USER); the
// API sets ("api-ms-win-core-file-l1-2-0"): KERNEL, and OLE for COM
// and the Windows Runtime
fn libraryName(path: []const u8, buf: *[64]u8) ?struct { zdl: []const u8, known: bool } {
    var base = path;
    if (std.mem.lastIndexOfAny(u8, base, "\\/:")) |i| base = base[i + 1 ..];
    if (std.mem.lastIndexOfScalar(u8, base, '.')) |i| base = base[0..i];
    if (base.len == 0 or base.len > buf.len) return null;
    for (base, 0..) |c, i| buf[i] = std.ascii.toUpper(c);
    const up = buf[0..base.len];
    if (std.mem.startsWith(u8, up, "API-MS-WIN-CORE-COM-") or std.mem.startsWith(u8, up, "API-MS-WIN-CORE-WINRT-"))
        return .{ .zdl = "OLE", .known = true };
    if (std.mem.startsWith(u8, up, "API-MS-WIN-CORE-")) return .{ .zdl = "KERNEL", .known = true };
    for (known) |kn| if (std.mem.eql(u8, up, kn.dll) or std.mem.eql(u8, up, kn.zdl)) return .{ .zdl = kn.zdl, .known = true };
    // a ZDL name, 16 characters at most (Module.name):
    if (up.len > 16) return null;
    return .{ .zdl = up, .known = false };
}

fn load(path: []const u8, only_loaded: bool) HANDLE {
    var nb: [64]u8 = undefined;
    const lib = libraryName(path, &nb) orelse {
        kern.setError(E.MOD_NOT_FOUND);
        return 0;
    };
    lock.take();
    for (modules.items) |m| if (std.mem.eql(u8, m.name[0..m.name_len], lib.zdl)) {
        lock.give();
        return m.handle;
    };
    lock.give();
    // GetModuleHandle: known libraries are loaded on the way,
    // others only found if loaded:
    const table: HANDLE = if (std.mem.eql(u8, lib.zdl, "KERNEL"))
        @intFromPtr(zdos.named(@TypeOf(kern.zdos_library), kern.zdos_library))
    else if (only_loaded and !lib.known) {
        kern.setError(E.MOD_NOT_FOUND);
        return 0;
    } else @intFromPtr(zdos.loadLibrary(lib.zdl) catch {
        kern.setError(E.MOD_NOT_FOUND);
        return 0;
    });
    const handle = peHeader() orelse {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return 0;
    };
    var m: Module = .{ .name = undefined, .name_len = lib.zdl.len, .table = table, .index = indexOf(table), .handle = handle };
    @memcpy(m.name[0..lib.zdl.len], lib.zdl);
    lock.take();
    // loaded meanwhile by another thread: its handle:
    for (modules.items) |o| if (std.mem.eql(u8, o.name[0..o.name_len], lib.zdl)) {
        lock.give();
        return o.handle;
    };
    modules.append(a, m) catch {};
    lock.give();
    return handle;
}

// The names past a library table: "ZNAM" and an X(function) line per
// slot (zdos.named, sdk/src/zdos_exports.h); null without them
fn namesOf(table: HANDLE) ?[]const u8 {
    const t: [*]const usize = @ptrFromInt(table);
    const n = t[0];
    if (n == 0 or n > 4096 or t[n + 1] != zdos.names_magic) return null;
    const p: [*:0]const u8 = @ptrFromInt(t[n + 2]);
    return std.mem.span(p);
}

// The names sorted with their slots, for binary search (empty without
// names or memory: nothing found by name then)
fn indexOf(table: HANDLE) []const Entry {
    const names = namesOf(table) orelse return &.{};
    var count: usize = 0;
    var lines = std.mem.tokenizeAny(u8, names, "\r\n");
    while (lines.next()) |raw| {
        if (isEntry(std.mem.trim(u8, raw, " \t"))) count += 1;
    }
    const index = a.alloc(Entry, count) catch return &.{};
    var slot: u32 = 1;
    lines.reset();
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (!isEntry(line)) continue;
        index[slot - 1] = .{ .name = line[2 .. line.len - 1], .slot = slot };
        slot += 1;
    }
    std.mem.sort(Entry, index, {}, struct {
        fn less(_: void, x: Entry, y: Entry) bool {
            return std.mem.lessThan(u8, x.name, y.name);
        }
    }.less);
    return index;
}

fn loaded(zdl: []const u8) ?Module {
    lock.take();
    defer lock.give();
    for (modules.items) |m| if (std.mem.eql(u8, m.name[0..m.name_len], zdl)) return m;
    return null;
}

fn moduleOf(h: HANDLE) ?Module {
    lock.take();
    defer lock.give();
    for (modules.items) |m| if (m.handle == h) return m;
    return null;
}

// The process's modules for ToolHelp: 0 the program, then the
// libraries loaded (their handle; the path into buf)
pub fn moduleAt(i: usize, buf: []u8) ?struct { handle: HANDLE, path: []const u8 } {
    if (i == 0) return .{ .handle = program_module, .path = modulePath(program_module, buf) orelse "" };
    lock.take();
    const m: ?Module = if (i - 1 < modules.items.len) modules.items[i - 1] else null;
    lock.give();
    const x = m orelse return null;
    return .{ .handle = x.handle, .path = modulePath(x.handle, buf) orelse "" };
}

pub fn GetModuleHandleW(name: CW) callconv(cc) HANDLE {
    if (name == null) return program_module;
    var buf: [kern.max_path]u8 = undefined;
    return load(zdos.win32.fromWide(name.?, -1, &buf), true);
}

pub fn GetModuleHandleA(name: CA) callconv(cc) HANDLE {
    return load(std.mem.span(name orelse return program_module), true);
}

const GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS: DWORD = 4;

pub fn GetModuleHandleExW(flags: DWORD, name: CW, out: *HANDLE) callconv(cc) BOOL {
    out.* = if (flags & GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS != 0) program_module else GetModuleHandleW(name);
    return @intFromBool(out.* != 0);
}

pub fn modulePath(h: HANDLE, buf: []u8) ?[]const u8 {
    if (h == 0 or h == program_module) {
        const n = kern.api().programs.program_path(buf.ptr, buf.len);
        return buf[0..@min(n, buf.len)];
    }
    const m = moduleOf(h) orelse return null;
    return std.fmt.bufPrint(buf, "{c}:\\LIBS\\{s}.ZDL", .{ files.bootDrive(), m.name[0..m.name_len] }) catch null;
}

// Cut to fit (and then cap, ERROR_INSUFFICIENT_BUFFER), as Windows
pub fn GetModuleFileNameW(h: HANDLE, out: ?[*]u16, cap: DWORD) callconv(cc) DWORD {
    var buf: [kern.max_path]u8 = undefined;
    const p = modulePath(h, &buf) orelse return @intCast(kern.failWith(E.MOD_NOT_FOUND));
    if (cap == 0 or out == null) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    const n = zdos.win32.toWide(p, out.?[0..cap]);
    if (kern.wideLen(p) >= cap) {
        kern.setError(E.INSUFFICIENT_BUFFER);
        return cap;
    }
    kern.setError(0);
    return @intCast(n);
}

pub fn GetModuleFileNameA(h: HANDLE, out: ?[*]u8, cap: DWORD) callconv(cc) DWORD {
    var buf: [kern.max_path]u8 = undefined;
    const p = modulePath(h, &buf) orelse return @intCast(kern.failWith(E.MOD_NOT_FOUND));
    if (cap == 0 or out == null) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    const n = @min(p.len, cap - 1);
    @memcpy(out.?[0..n], p[0..n]);
    out.?[n] = 0;
    if (p.len >= cap) {
        kern.setError(E.INSUFFICIENT_BUFFER);
        return cap;
    }
    kern.setError(0);
    return @intCast(n);
}

pub fn LoadLibraryW(name: CW) callconv(cc) HANDLE {
    var buf: [kern.max_path]u8 = undefined;
    return load(zdos.win32.fromWide(name orelse return @intCast(kern.failWith(E.INVALID_PARAMETER)), -1, &buf), false);
}

pub fn LoadLibraryA(name: CA) callconv(cc) HANDLE {
    return load(std.mem.span(name orelse return @intCast(kern.failWith(E.INVALID_PARAMETER))), false);
}

pub fn LoadLibraryExW(name: CW, _: HANDLE, _: DWORD) callconv(cc) HANDLE {
    return LoadLibraryW(name);
}

pub fn LoadLibraryExA(name: CA, _: HANDLE, _: DWORD) callconv(cc) HANDLE {
    return LoadLibraryA(name);
}

// Libraries stay until the program ends
pub fn FreeLibrary(_: HANDLE) callconv(cc) BOOL {
    return 1;
}

pub fn FreeLibraryAndExitThread(_: HANDLE, code: DWORD) callconv(cc) noreturn {
    threads.ExitThread(code);
}

// FUNCTIONS: by name through the names in the library (its slot),
// else in its partner ZDL: Windows has them in this DLL, ZDOS in that
// one (USER32's DrawText in GDI, KERNEL32's Reg* in ADVAPI ...); by
// number (ordinal) through the DLL's numbers (ordinals.zig)

const partners = [_]struct { zdl: []const u8, also: []const []const u8 }{
    .{ .zdl = "USER", .also = &.{ "GDI", "LEGACY" } },
    .{ .zdl = "KERNEL", .also = &.{ "ADVAPI", "WINMM", "USER", "SHLWAPI", "VERSION", "LEGACY" } },
    .{ .zdl = "GDI", .also = &.{"LEGACY"} },
    .{ .zdl = "SHELL", .also = &.{"SHLWAPI"} },
    .{ .zdl = "SHLWAPI", .also = &.{"SHELL"} },
    .{ .zdl = "OLEAUT", .also = &.{"OLE"} },
};

fn slotOf(m: Module, want: []const u8) ?*anyopaque {
    const table: [*]const usize = @ptrFromInt(m.table);
    var lo: usize = 0;
    var hi: usize = m.index.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        switch (std.mem.order(u8, m.index[mid].name, want)) {
            .lt => lo = mid + 1,
            .gt => hi = mid,
            .eq => {
                const slot = m.index[mid].slot;
                return if (slot > table[0]) null else @ptrFromInt(table[slot]);
            },
        }
    }
    return null;
}

// PARTNER NAMES: hashes of the names a partner library has (from its
// type in the zdos module), so a miss loads a partner only where the
// name may be; partners already loaded are searched directly

fn nameHash(s: []const u8) u32 {
    return std.hash.Fnv1a_32.hash(s);
}

fn hashesOf(comptime Api: type) []const u32 {
    const fields = @typeInfo(Api).@"struct".fields[1..];
    return &struct {
        const sorted: [fields.len]u32 = blk: {
            @setEvalBranchQuota(400 * fields.len + 1000);
            var h: [fields.len]u32 = undefined;
            for (fields, 0..) |f, i| h[i] = nameHash(f.name);
            std.mem.sort(u32, &h, {}, std.sort.asc(u32));
            break :blk h;
        };
    }.sorted;
}

const partner_names = [_]struct { zdl: []const u8, hashes: []const u32 }{
    .{ .zdl = "GDI", .hashes = hashesOf(zdos.gdi_api.Api) },
    .{ .zdl = "LEGACY", .hashes = hashesOf(zdos.legacy_api.Api) },
    .{ .zdl = "ADVAPI", .hashes = hashesOf(zdos.advapi_api.Api) },
    .{ .zdl = "WINMM", .hashes = hashesOf(zdos.winmm_api.Api) },
    .{ .zdl = "USER", .hashes = hashesOf(zdos.user_api.Api) },
    .{ .zdl = "SHLWAPI", .hashes = hashesOf(zdos.shlwapi_api.Api) },
    .{ .zdl = "VERSION", .hashes = hashesOf(zdos.version_api.Api) },
    .{ .zdl = "SHELL", .hashes = hashesOf(zdos.shell_api.Api) },
    .{ .zdl = "OLE", .hashes = hashesOf(zdos.ole_api.Api) },
};

// Whether partner zdl may have the name (without loading it):
fn listed(zdl: []const u8, want: []const u8) bool {
    for (partner_names) |p| if (std.mem.eql(u8, p.zdl, zdl)) {
        const h = nameHash(want);
        return std.sort.binarySearch(u32, p.hashes, h, struct {
            fn order(x: u32, y: u32) std.math.Order {
                return std.math.order(x, y);
            }
        }.order) != null;
    };
    return false;
}

// An X(name) line, or P(name) (only for Windows programs)
fn isEntry(line: []const u8) bool {
    return line.len > 3 and (std.mem.startsWith(u8, line, "X(") or std.mem.startsWith(u8, line, "P(")) and std.mem.endsWith(u8, line, ")");
}

fn find(m: Module, want: []const u8) ?*anyopaque {
    if (slotOf(m, want)) |p| return p;
    for (partners) |pt| if (std.mem.eql(u8, m.name[0..m.name_len], pt.zdl)) {
        for (pt.also) |z| {
            if (loaded(z)) |o| {
                if (slotOf(o, want)) |p| return p;
                continue;
            }
            if (!listed(z, want)) continue;
            const t = load(z, false);
            if (t == 0) continue;
            if (moduleOf(t)) |o| if (slotOf(o, want)) |p| return p;
        }
    };
    return null;
}

// A number's name: the DLL's numbers, else (a handle's ZDL serving
// several DLLs) the first of them that has numbers
fn ordinalName(m: Module, dll: ?[]const u8, n: u16) ?[]const u8 {
    if (dll) |d| return ordinals.name(d, n);
    for (known) |kn| if (std.mem.eql(u8, kn.zdl, m.name[0..m.name_len])) {
        if (ordinals.name(kn.dll, n)) |s| return s;
    };
    return null;
}

fn procOf(h: HANDLE, dll: ?[]const u8, name: ?[*:0]const u8) ?*anyopaque {
    const n = name orelse return null;
    const m = (if (h == program_module) null else moduleOf(h)) orelse return null;
    const want = if (@intFromPtr(n) < 0x10000)
        ordinalName(m, dll, @intCast(@intFromPtr(n))) orelse return null
    else
        std.mem.span(n);
    return find(m, want);
}

pub fn GetProcAddress(h: HANDLE, name: CA) callconv(cc) ?*anyopaque {
    return procOf(h, null, name) orelse {
        kern.setError(E.PROC_NOT_FOUND);
        return null;
    };
}

// The PE loader's import: DLL ("WS2_32.dll") and a name or (null) a number
pub fn importProc(dll: []const u8, name: ?[*:0]const u8, ordinal: u16) ?*anyopaque {
    const h = load(dll, false);
    if (h == 0) return null;
    var nb: [64]u8 = undefined;
    var base = dll;
    if (std.mem.lastIndexOfAny(u8, base, "\\/:")) |i| base = base[i + 1 ..];
    if (std.mem.lastIndexOfScalar(u8, base, '.')) |i| base = base[0..i];
    if (base.len > nb.len) return null;
    const up = std.ascii.upperString(nb[0..base.len], base);
    return procOf(h, up, name orelse @ptrFromInt(ordinal));
}

pub fn DisableThreadLibraryCalls(_: HANDLE) callconv(cc) BOOL {
    return 1;
}

// THE COMMAND LINE: "the program's path" and its arguments

var line_lock: kern.Lock = .{};
var line_a: ?[:0]u8 = null;
var line_w: ?[:0]u16 = null;

fn commandLine() ?[:0]u8 {
    line_lock.take();
    defer line_lock.give();
    if (line_a) |l| return l;
    var pb: [kern.max_path]u8 = undefined;
    const n = kern.api().programs.program_path(&pb, pb.len);
    const args = zdos.library_args;
    const s = std.fmt.allocPrintZ(a, "\"{s}\"{s}{s}", .{ pb[0..@min(n, pb.len)], if (args.len > 0) " " else "", args }) catch return null;
    line_a = s;
    return s;
}

pub fn GetCommandLineA() callconv(cc) ?[*:0]u8 {
    return (commandLine() orelse return null).ptr;
}

pub fn GetCommandLineW() callconv(cc) ?[*:0]u16 {
    const s = commandLine() orelse return null;
    line_lock.take();
    defer line_lock.give();
    if (line_w) |l| return l.ptr;
    const w = a.allocSentinel(u16, kern.wideLen(s), 0) catch return null;
    _ = zdos.win32.toWide(s, w[0 .. w.len + 1]);
    line_w = w;
    return w.ptr;
}

// VARIABLES

// For SearchPath (files.zig): the program's folder, a variable, \SYSTEM
pub fn ownFolder(buf: []u8) []const u8 {
    const p = modulePath(program_module, buf) orelse return "";
    return p[0 .. std.mem.lastIndexOfScalar(u8, p, '\\') orelse 0];
}

pub fn variable(name: []const u8, buf: []u8) ?[]const u8 {
    return getVar(name, buf);
}

pub fn systemFolder(buf: []u8) []const u8 {
    return systemDir(buf);
}

fn getVar(name: []const u8, buf: []u8) ?[]const u8 {
    const n = kern.api().programs.get_var(name.ptr, name.len, buf.ptr, buf.len);
    if (n < 0) return windowsVar(name, buf);
    return buf[0..@min(@as(usize, @intCast(n)), buf.len)];
}

// Windows' standard variables, unset: from ZDOS's (HOME, SYSTEMDRIVE),
// the folders SHELL.ZDL gives for them
fn windowsVar(name: []const u8, buf: []u8) ?[]const u8 {
    var hb: [512]u8 = undefined;
    var db: [8]u8 = undefined;
    const drive: u8 = if (rawVar("SYSTEMDRIVE", &db)) |d| (if (d.len > 0) d[0] else 'C') else 'C';
    const eq = std.ascii.eqlIgnoreCase;
    if (eq(name, "SystemDrive")) return std.fmt.bufPrint(buf, "{c}:", .{drive}) catch null;
    if (eq(name, "SystemRoot") or eq(name, "windir")) return std.fmt.bufPrint(buf, "{c}:\\SYSTEM", .{drive}) catch null;
    if (eq(name, "ProgramFiles") or eq(name, "ProgramFiles(x86)") or eq(name, "ProgramW6432")) return std.fmt.bufPrint(buf, "{c}:\\PROGRAMS", .{drive}) catch null;
    if (eq(name, "ProgramData") or eq(name, "ALLUSERSPROFILE")) return std.fmt.bufPrint(buf, "{c}:\\PROGRAMS\\DATA", .{drive}) catch null;
    const home = rawVar("HOME", &hb) orelse (std.fmt.bufPrint(&hb, "{c}:\\USERS\\ROOT", .{drive}) catch return null);
    if (eq(name, "USERPROFILE")) return std.fmt.bufPrint(buf, "{s}", .{home}) catch null;
    if (eq(name, "APPDATA")) return std.fmt.bufPrint(buf, "{s}\\AppData", .{home}) catch null;
    if (eq(name, "LOCALAPPDATA")) {
        var ab: [512]u8 = undefined;
        if (rawVar("APPDATA", &ab)) |v| return std.fmt.bufPrint(buf, "{s}", .{v}) catch null;
        return std.fmt.bufPrint(buf, "{s}\\AppData", .{home}) catch null;
    }
    return null;
}

fn rawVar(name: []const u8, buf: []u8) ?[]const u8 {
    const n = kern.api().programs.get_var(name.ptr, name.len, buf.ptr, buf.len);
    if (n < 0) return null;
    return buf[0..@min(@as(usize, @intCast(n)), buf.len)];
}

pub fn GetEnvironmentVariableW(name: CW, out: ?[*]u16, cap: DWORD) callconv(cc) DWORD {
    var nb: [256]u8 = undefined;
    var vb: [4096]u8 = undefined;
    const v = getVar(zdos.win32.fromWide(name orelse return @intCast(kern.failWith(E.INVALID_PARAMETER)), -1, &nb), &vb) orelse return @intCast(kern.failWith(E.ENVVAR_NOT_FOUND));
    return kern.outW(v, out, cap);
}

pub fn GetEnvironmentVariableA(name: CA, out: ?[*]u8, cap: DWORD) callconv(cc) DWORD {
    var vb: [4096]u8 = undefined;
    const v = getVar(std.mem.span(name orelse return @intCast(kern.failWith(E.INVALID_PARAMETER))), &vb) orelse return @intCast(kern.failWith(E.ENVVAR_NOT_FOUND));
    return kern.outA(v, out, cap);
}

fn setVar(name: []const u8, value: ?[]const u8) BOOL {
    const v = value orelse "";
    return if (kern.api().programs.set_var(name.ptr, name.len, v.ptr, v.len)) 1 else kern.fail();
}

pub fn SetEnvironmentVariableW(name: CW, value: CW) callconv(cc) BOOL {
    var nb: [256]u8 = undefined;
    var vb: [4096]u8 = undefined;
    const n = zdos.win32.fromWide(name orelse return kern.failWith(E.INVALID_PARAMETER), -1, &nb);
    return setVar(n, if (value) |v| zdos.win32.fromWide(v, -1, &vb) else null);
}

pub fn SetEnvironmentVariableA(name: CA, value: CA) callconv(cc) BOOL {
    return setVar(std.mem.span(name orelse return kern.failWith(E.INVALID_PARAMETER)), if (value) |v| std.mem.span(v) else null);
}

// NAME=value\0 ... \0\0, from the program's variables
pub fn GetEnvironmentStringsW() callconv(cc) ?[*]u16 {
    var list: std.ArrayListUnmanaged(u16) = .empty;
    var buf: [4096]u8 = undefined;
    var i: u32 = 0;
    while (true) : (i += 1) {
        const n = kern.api().programs.var_at(i, &buf, buf.len);
        if (n < 0) break;
        const s = buf[0..@min(@as(usize, @intCast(n)), buf.len)];
        const at = list.items.len;
        list.resize(a, at + kern.wideLen(s) + 1) catch break;
        _ = zdos.win32.toWide(s, list.items[at..]);
    }
    list.append(a, 0) catch {};
    const out = memory.alloc(list.items.len * 2, false) orelse {
        list.deinit(a);
        return null;
    };
    const w: [*]u16 = @ptrCast(@alignCast(out));
    @memcpy(w[0..list.items.len], list.items);
    list.deinit(a);
    return w;
}

pub fn FreeEnvironmentStringsW(p: ?[*]u16) callconv(cc) BOOL {
    memory.free(@ptrCast(p));
    return 1;
}

// %NAME% as its value (unknown ones stay); the length with the 0
pub fn ExpandEnvironmentStringsW(src: CW, out: ?[*]u16, cap: DWORD) callconv(cc) DWORD {
    var sb: [4096]u8 = undefined;
    const s = zdos.win32.fromWide(src orelse return @intCast(kern.failWith(E.INVALID_PARAMETER)), -1, &sb);
    var res: std.ArrayListUnmanaged(u8) = .empty;
    defer res.deinit(a);
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '%') if (std.mem.indexOfScalarPos(u8, s, i + 1, '%')) |end| {
            var vb: [4096]u8 = undefined;
            if (end > i + 1) if (getVar(s[i + 1 .. end], &vb)) |v| {
                res.appendSlice(a, v) catch {};
                i = end + 1;
                continue;
            };
        };
        res.append(a, s[i]) catch {};
        i += 1;
    }
    const need: DWORD = @intCast(kern.wideLen(res.items) + 1);
    if (out != null and cap >= need) _ = zdos.win32.toWide(res.items, out.?[0..cap]);
    return need;
}

pub fn GetStartupInfoW(out: *k.STARTUPINFOW) callconv(cc) void {
    out.* = std.mem.zeroes(k.STARTUPINFOW);
    out.cb = @sizeOf(k.STARTUPINFOW);
    out.hStdInput = files.GetStdHandle(0xFFFFFFF6);
    out.hStdOutput = files.GetStdHandle(0xFFFFFFF5);
    out.hStdError = files.GetStdHandle(0xFFFFFFF4);
}

pub fn GetStartupInfoA(out: *k.STARTUPINFOA) callconv(cc) void {
    out.* = std.mem.zeroes(k.STARTUPINFOA);
    out.cb = @sizeOf(k.STARTUPINFOA);
    out.hStdInput = files.GetStdHandle(0xFFFFFFF6);
    out.hStdOutput = files.GetStdHandle(0xFFFFFFF5);
    out.hStdError = files.GetStdHandle(0xFFFFFFF4);
}

// THE SYSTEM: \SYSTEM on the boot drive stands for Windows' folders

fn systemDir(buf: []u8) []const u8 {
    return std.fmt.bufPrint(buf, "{c}:\\SYSTEM", .{files.bootDrive()}) catch "C:\\SYSTEM";
}

fn dirOut(out: ?[*]u16, cap: UINT) UINT {
    var buf: [32]u8 = undefined;
    return kern.outW(systemDir(&buf), out, cap);
}

fn dirOutA(out: ?[*]u8, cap: UINT) UINT {
    var buf: [32]u8 = undefined;
    return kern.outA(systemDir(&buf), out, cap);
}

pub fn GetSystemDirectoryW(out: ?[*]u16, cap: UINT) callconv(cc) UINT {
    return dirOut(out, cap);
}

pub fn GetSystemDirectoryA(out: ?[*]u8, cap: UINT) callconv(cc) UINT {
    return dirOutA(out, cap);
}

pub fn GetWindowsDirectoryW(out: ?[*]u16, cap: UINT) callconv(cc) UINT {
    return dirOut(out, cap);
}

pub fn GetWindowsDirectoryA(out: ?[*]u8, cap: UINT) callconv(cc) UINT {
    return dirOutA(out, cap);
}

pub fn computerName(buf: []u8) []const u8 {
    const v = getVar("HOSTNAME", buf) orelse "ZDOS";
    const n = @min(v.len, 15); // MAX_COMPUTERNAME_LENGTH
    for (buf[0..n], v[0..n]) |*d, c| d.* = std.ascii.toUpper(c);
    return buf[0..n];
}

pub fn GetComputerNameW(out: ?[*]u16, size: *DWORD) callconv(cc) BOOL {
    var buf: [64]u8 = undefined;
    const name = computerName(&buf);
    if (out == null or size.* < name.len + 1) {
        size.* = @intCast(name.len + 1);
        return kern.failWith(111); // ERROR_BUFFER_OVERFLOW
    }
    size.* = @intCast(zdos.win32.toWide(name, out.?[0 .. name.len + 1]));
    return 1;
}

pub fn GetComputerNameA(out: ?[*]u8, size: *DWORD) callconv(cc) BOOL {
    var buf: [64]u8 = undefined;
    const name = computerName(&buf);
    if (out == null or size.* < name.len + 1) {
        size.* = @intCast(name.len + 1);
        return kern.failWith(111);
    }
    @memcpy(out.?[0..name.len], name);
    out.?[name.len] = 0;
    size.* = @intCast(name.len);
    return 1;
}

// THE VERSION: Windows 10 (what programs check against)

const major = 10;
const minor = 0;
const build = 19045;

pub fn GetVersion() callconv(cc) DWORD {
    return major | (minor << 8) | (build << 16);
}

// ntdll's: the build with 0xF0000000 (a free build) as Windows has it
pub fn RtlGetNtVersionNumbers(maj: ?*DWORD, min: ?*DWORD, bld: ?*DWORD) callconv(cc) void {
    if (maj) |p| p.* = major;
    if (min) |p| p.* = minor;
    if (bld) |p| p.* = build | 0xF0000000;
}

pub fn GetVersionExW(out: *k.OSVERSIONINFOEXW) callconv(cc) BOOL {
    const size = out.dwOSVersionInfoSize;
    if (size != 276 and size != @sizeOf(k.OSVERSIONINFOEXW)) return kern.failWith(E.INSUFFICIENT_BUFFER);
    const bytes: [*]u8 = @ptrCast(out);
    @memset(bytes[4..size], 0);
    out.dwMajorVersion = major;
    out.dwMinorVersion = minor;
    out.dwBuildNumber = build;
    out.dwPlatformId = 2; // VER_PLATFORM_WIN32_NT
    // VER_NT_WORKSTATION:
    if (size == @sizeOf(k.OSVERSIONINFOEXW)) out.wProductType = 1;
    return 1;
}

pub fn GetVersionExA(out: *k.OSVERSIONINFOEXA) callconv(cc) BOOL {
    const size = out.dwOSVersionInfoSize;
    if (size != 148 and size != @sizeOf(k.OSVERSIONINFOEXA)) return kern.failWith(E.INSUFFICIENT_BUFFER);
    const bytes: [*]u8 = @ptrCast(out);
    @memset(bytes[4..size], 0);
    out.dwMajorVersion = major;
    out.dwMinorVersion = minor;
    out.dwBuildNumber = build;
    out.dwPlatformId = 2;
    if (size == @sizeOf(k.OSVERSIONINFOEXA)) out.wProductType = 1;
    return 1;
}

pub fn GetSystemInfo(out: *k.SYSTEM_INFO) callconv(cc) void {
    const arch: u16, const kind: u32 = switch (builtin.cpu.arch) {
        .x86_64 => .{ 9, 8664 }, // PROCESSOR_ARCHITECTURE_AMD64
        .aarch64 => .{ 12, 0 }, // PROCESSOR_ARCHITECTURE_ARM64
        .riscv64 => .{ 0xFFFF, 0 }, // PROCESSOR_ARCHITECTURE_UNKNOWN
        // PROCESSOR_ARCHITECTURE_INTEL, PROCESSOR_INTEL_PENTIUM:
        else => .{ 0, 586 },
    };
    const n = kern.api().cores.count();
    out.* = .{
        .wProcessorArchitecture = arch,
        .wReserved = 0,
        .dwPageSize = 4096,
        .lpMinimumApplicationAddress = 0x10000,
        .lpMaximumApplicationAddress = std.math.maxInt(usize) >> 1,
        .dwActiveProcessorMask = if (n >= @bitSizeOf(usize)) std.math.maxInt(usize) else (@as(usize, 1) << @intCast(n)) - 1,
        .dwNumberOfProcessors = n,
        .dwProcessorType = kind,
        .dwAllocationGranularity = 65536,
        .wProcessorLevel = 6,
        .wProcessorRevision = 0,
    };
}

pub fn GetNativeSystemInfo(out: *k.SYSTEM_INFO) callconv(cc) void {
    GetSystemInfo(out);
}

// CPUID's feature bits (x86); others: the CPU's baseline
fn cpuid(leaf: u32) [4]u32 {
    var eax: u32 = undefined;
    var ebx: u32 = undefined;
    var ecx: u32 = undefined;
    var edx: u32 = undefined;
    asm volatile ("cpuid"
        : [a] "={eax}" (eax),
          [b] "={ebx}" (ebx),
          [c] "={ecx}" (ecx),
          [d] "={edx}" (edx),
        : [l] "{eax}" (leaf),
          [z] "{ecx}" (@as(u32, 0)),
    );
    return .{ eax, ebx, ecx, edx };
}

pub fn IsProcessorFeaturePresent(f: DWORD) callconv(cc) BOOL {
    switch (builtin.cpu.arch) {
        .x86, .x86_64 => {
            const one = cpuid(1);
            const edx = one[3];
            const ecx = one[2];
            return @intFromBool(switch (f) {
                0 => true, // PF_FLOATING_POINT_PRECISION_ERRATA: no
                2 => edx & (1 << 8) != 0, // PF_COMPARE_EXCHANGE_DOUBLE
                3 => edx & (1 << 23) != 0, // PF_MMX_INSTRUCTIONS_AVAILABLE
                6 => edx & (1 << 25) != 0, // PF_XMMI_INSTRUCTIONS_AVAILABLE
                8 => edx & (1 << 4) != 0, // PF_RDTSC_INSTRUCTION_AVAILABLE
                10 => edx & (1 << 26) != 0, // PF_XMMI64_INSTRUCTIONS_AVAILABLE
                12 => true, // PF_NX_ENABLED
                13 => ecx & 1 != 0, // PF_SSE3_INSTRUCTIONS_AVAILABLE
                14 => ecx & (1 << 13) != 0, // PF_COMPARE_EXCHANGE128
                17 => ecx & (1 << 27) != 0, // PF_XSAVE_ENABLED: OSXSAVE
                36 => ecx & (1 << 9) != 0, // PF_SSSE3_INSTRUCTIONS_AVAILABLE
                37 => ecx & (1 << 19) != 0, // PF_SSE4_1_INSTRUCTIONS_AVAILABLE
                38 => ecx & (1 << 20) != 0, // PF_SSE4_2_INSTRUCTIONS_AVAILABLE
                39 => ecx & (1 << 28) != 0, // PF_AVX_INSTRUCTIONS_AVAILABLE
                // PF_AVX2_INSTRUCTIONS_AVAILABLE:
                40 => cpuid(7)[1] & (1 << 5) != 0,
                // PF_FASTFAIL_AVAILABLE (23), PF_AVX512F (41), the rest:
                else => false,
            });
        },
        .aarch64 => return @intFromBool(switch (f) {
            19 => true, // PF_ARM_NEON_INSTRUCTIONS_AVAILABLE
            // PF_ARM_V8_INSTRUCTIONS_AVAILABLE, PF_ARM_V8_CRYPTO:
            29, 30 => true,
            31 => true, // PF_ARM_V8_CRC32
            else => false,
        }),
        else => return 0,
    }
}

pub fn IsWow64Process(_: HANDLE, out: *BOOL) callconv(cc) BOOL {
    out.* = 0;
    return 1;
}

// One address space: pointers kept as they are
pub fn EncodePointer(p: ?*anyopaque) callconv(cc) ?*anyopaque {
    return p;
}

pub fn DecodePointer(p: ?*anyopaque) callconv(cc) ?*anyopaque {
    return p;
}

// EXCEPTIONS: no SEH at the source level; one raised ends the program

pub var filter: ?k.TOP_FILTER = null;

pub fn SetUnhandledExceptionFilter(f: ?k.TOP_FILTER) callconv(cc) ?k.TOP_FILTER {
    const old = filter;
    filter = f;
    return old;
}

pub fn UnhandledExceptionFilter(_: ?*anyopaque) callconv(cc) i32 {
    return 1; // EXCEPTION_EXECUTE_HANDLER: the program ends
}

pub fn Beep(_: DWORD, _: DWORD) callconv(cc) BOOL {
    return 1;
}

// a * b / c, rounded half away from zero; -1 on overflow or c 0
pub fn MulDiv(x: i32, y: i32, z: i32) callconv(cc) i32 {
    if (z == 0) return -1;
    const p = @as(i64, x) * y;
    const half = @divTrunc(@as(i64, if (z < 0) -z else z), 2);
    const r = @divTrunc(if ((p < 0) != (z < 0)) p - half else p + half, z);
    if (r > std.math.maxInt(i32) or r < std.math.minInt(i32)) return -1;
    return @intCast(r);
}

// ATOMS: strings by number (0xC000 up); "#123" and numbers below
// 0xC000 are integer atoms. Global atoms (GlobalAddAtom ...) and the
// program's local ones (AddAtom ...) are two tables, as on Windows

const Atoms = struct {
    lock: kern.Lock = .{},
    list: std.ArrayListUnmanaged(?struct { name: []u8, refs: u32 }) = .empty,
};

var global_atoms: Atoms = .{};
var local_atoms: Atoms = .{};

fn integerAtom(name: []const u8) ?u16 {
    if (name.len < 2 or name[0] != '#') return null;
    return std.fmt.parseInt(u16, name[1..], 10) catch null;
}

fn addAtom(t: *Atoms, name: []const u8, only_find: bool) u16 {
    if (integerAtom(name)) |v| return v;
    t.lock.take();
    defer t.lock.give();
    for (t.list.items, 0..) |*slot, i| if (slot.*) |*at| {
        if (std.ascii.eqlIgnoreCase(at.name, name)) {
            if (!only_find) at.refs += 1;
            return @intCast(0xC000 + i);
        }
    };
    if (only_find) {
        kern.setError(E.FILE_NOT_FOUND);
        return 0;
    }
    const copy = a.dupe(u8, name) catch return 0;
    t.list.append(a, .{ .name = copy, .refs = 1 }) catch {
        a.free(copy);
        return 0;
    };
    return @intCast(0xC000 + t.list.items.len - 1);
}

// A name argument: an integer atom (MAKEINTATOM) or a string
fn atomW(t: *Atoms, name: CW, only_find: bool) u16 {
    const p = name orelse return 0;
    if (@intFromPtr(p) < 0x10000) return @intCast(@intFromPtr(p));
    var buf: [256]u8 = undefined;
    return addAtom(t, zdos.win32.fromWide(p, -1, &buf), only_find);
}

fn atomA(t: *Atoms, name: CA, only_find: bool) u16 {
    const p = name orelse return 0;
    if (@intFromPtr(p) < 0x10000) return @intCast(@intFromPtr(p));
    return addAtom(t, std.mem.span(p), only_find);
}

fn deleteAtom(t: *Atoms, atom: u16) u16 {
    if (atom < 0xC000) return 0;
    t.lock.take();
    defer t.lock.give();
    const i = atom - 0xC000;
    if (i >= t.list.items.len) return atom;
    if (t.list.items[i]) |*at| {
        at.refs -= 1;
        if (at.refs == 0) {
            a.free(at.name);
            t.list.items[i] = null;
        }
    }
    return 0;
}

// The atom's name as UTF-8 in buf; null: no such atom
fn atomName(t: *Atoms, atom: u16, buf: []u8) ?[]const u8 {
    if (atom < 0xC000) return std.fmt.bufPrint(buf, "#{d}", .{atom}) catch null;
    t.lock.take();
    defer t.lock.give();
    const i = atom - 0xC000;
    if (i >= t.list.items.len or t.list.items[i] == null) return null;
    const name = t.list.items[i].?.name;
    const n = @min(name.len, buf.len);
    @memcpy(buf[0..n], name[0..n]);
    return buf[0..n];
}

fn atomNameW(t: *Atoms, atom: u16, out: ?[*]u16, cap: i32) UINT {
    if (cap <= 0 or out == null) return 0;
    var tmp: [256]u8 = undefined;
    const name = atomName(t, atom, &tmp) orelse return @intCast(kern.failWith(E.INVALID_HANDLE));
    return @intCast(zdos.win32.toWide(name, out.?[0..@intCast(cap)]));
}

fn atomNameA(t: *Atoms, atom: u16, out: ?[*]u8, cap: i32) UINT {
    const o = out orelse return 0;
    if (cap <= 0) return 0;
    var tmp: [256]u8 = undefined;
    const name = atomName(t, atom, &tmp) orelse return @intCast(kern.failWith(E.INVALID_HANDLE));
    const m = @min(name.len, @as(usize, @intCast(cap)) - 1);
    @memcpy(o[0..m], name[0..m]);
    o[m] = 0;
    return @intCast(m);
}

pub fn GlobalAddAtomW(name: CW) callconv(cc) u16 {
    return atomW(&global_atoms, name, false);
}

pub fn GlobalAddAtomA(name: CA) callconv(cc) u16 {
    return atomA(&global_atoms, name, false);
}

pub fn GlobalFindAtomW(name: CW) callconv(cc) u16 {
    return atomW(&global_atoms, name, true);
}

pub fn GlobalFindAtomA(name: CA) callconv(cc) u16 {
    return atomA(&global_atoms, name, true);
}

pub fn GlobalDeleteAtom(atom: u16) callconv(cc) u16 {
    return deleteAtom(&global_atoms, atom);
}

pub fn GlobalGetAtomNameW(atom: u16, out: ?[*]u16, cap: i32) callconv(cc) UINT {
    return atomNameW(&global_atoms, atom, out, cap);
}

pub fn AddAtomW(name: CW) callconv(cc) u16 {
    return atomW(&local_atoms, name, false);
}

pub fn AddAtomA(name: CA) callconv(cc) u16 {
    return atomA(&local_atoms, name, false);
}

pub fn FindAtomW(name: CW) callconv(cc) u16 {
    return atomW(&local_atoms, name, true);
}

pub fn FindAtomA(name: CA) callconv(cc) u16 {
    return atomA(&local_atoms, name, true);
}

pub fn DeleteAtom(atom: u16) callconv(cc) u16 {
    return deleteAtom(&local_atoms, atom);
}

pub fn GetAtomNameW(atom: u16, out: ?[*]u16, cap: i32) callconv(cc) UINT {
    return atomNameW(&local_atoms, atom, out, cap);
}

pub fn GetAtomNameA(atom: u16, out: ?[*]u8, cap: i32) callconv(cc) UINT {
    return atomNameA(&local_atoms, atom, out, cap);
}

// RESTARTS (Windows' after updates or a hang): the registration kept only;
// the product: Professional

var restart_line: [1024]u16 = undefined;
var restart_len: usize = 0;
var restart_flags: DWORD = 0;
var restart_set = false;

pub fn RegisterApplicationRestart(line: CW, flags: DWORD) callconv(cc) i32 {
    const s = if (line) |p| std.mem.span(p) else &[_]u16{};
    // E_INVALIDARG:
    if (s.len >= restart_line.len) return @bitCast(@as(u32, 0x80070057));
    @memcpy(restart_line[0..s.len], s);
    restart_len = s.len;
    restart_flags = flags;
    restart_set = true;
    return 0;
}

pub fn UnregisterApplicationRestart() callconv(cc) i32 {
    restart_set = false;
    return 0;
}

pub fn GetApplicationRestartSettings(_: HANDLE, out: ?[*]u16, size: ?*DWORD, flags: ?*DWORD) callconv(cc) i32 {
    // HRESULT_FROM_WIN32(ERROR_NOT_FOUND):
    if (!restart_set) return @bitCast(@as(u32, 0x80070490));
    const sz = size orelse return @bitCast(@as(u32, 0x80070057));
    if (flags) |f| f.* = restart_flags;
    if (out == null or sz.* < restart_len + 1) {
        sz.* = @intCast(restart_len + 1);
        // HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER):
        return if (out == null) 0 else @bitCast(@as(u32, 0x8007007A));
    }
    @memcpy(out.?[0..restart_len], restart_line[0..restart_len]);
    out.?[restart_len] = 0;
    sz.* = @intCast(restart_len + 1);
    return 0;
}

pub fn GetProductInfo(_: DWORD, _: DWORD, _: DWORD, _: DWORD, out: ?*DWORD) callconv(cc) BOOL {
    (out orelse return 0).* = 0x30; // PRODUCT_PROFESSIONAL
    return 1;
}

// The process's program file: this one's (others: not here)
pub fn QueryFullProcessImageNameW(h: HANDLE, _: DWORD, out: ?[*]u16, size: ?*DWORD) callconv(cc) BOOL {
    const sz = size orelse return kern.failWith(E.INVALID_PARAMETER);
    if (h != kern.current_process and @import("threads.zig").GetProcessId(h) != @import("threads.zig").GetCurrentProcessId())
        return kern.failWith(E.INVALID_HANDLE);
    const n = GetModuleFileNameW(0, out, sz.*);
    if (n == 0 or n >= sz.*) return kern.failWith(E.INSUFFICIENT_BUFFER);
    sz.* = n;
    return 1;
}

pub fn QueryFullProcessImageNameA(h: HANDLE, _: DWORD, out: ?[*]u8, size: ?*DWORD) callconv(cc) BOOL {
    const sz = size orelse return kern.failWith(E.INVALID_PARAMETER);
    if (h != kern.current_process and @import("threads.zig").GetProcessId(h) != @import("threads.zig").GetCurrentProcessId())
        return kern.failWith(E.INVALID_HANDLE);
    const n = GetModuleFileNameA(0, out, sz.*);
    if (n == 0 or n >= sz.*) return kern.failWith(E.INSUFFICIENT_BUFFER);
    sz.* = n;
    return 1;
}

// DBGHELP: a PE image's headers (its "PE" signature's place);
// crash dumps: none written

pub fn ImageNtHeader(base: ?*anyopaque) callconv(cc) ?*anyopaque {
    const b: [*]const u8 = @ptrCast(base orelse return null);
    if (b[0] != 'M' or b[1] != 'Z') return null;
    const at = std.mem.readInt(u32, b[0x3C..][0..4], .little);
    if (at == 0 or at > 0x10000000) return null;
    if (!std.mem.eql(u8, b[at..][0..4], "PE\x00\x00")) return null;
    return @ptrCast(@constCast(b + at));
}

pub fn MiniDumpWriteDump(_: HANDLE, _: DWORD, _: HANDLE, _: DWORD, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque) callconv(cc) BOOL {
    return kern.failWith(E.NOT_SUPPORTED);
}

pub fn GetModuleHandleExA(flags: DWORD, name: ?[*:0]const u8, out: *HANDLE) callconv(cc) BOOL {
    out.* = if (flags & GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS != 0) program_module else GetModuleHandleA(name);
    return @intFromBool(out.* != 0);
}

// LoadModule: a program started as WinExec does, its parameters'
// command tail (a length byte, then the text) after its name;
// above 31 when it started
pub fn LoadModule(name: ?[*:0]const u8, params: ?*const anyopaque) callconv(cc) DWORD {
    const n = std.mem.span(name orelse return 2);
    var line: [kern.max_path + 260]u8 = undefined;
    var len: usize = 0;
    const q = std.fmt.bufPrint(&line, "\"{s}\"", .{n}) catch return 2;
    len = q.len;
    if (params) |p| {
        // LOADPARMS32: environment, the command tail, show:
        const tail_p: *align(1) const ?[*]const u8 = @ptrCast(@as([*]const u8, @ptrCast(p)) + @sizeOf(usize));
        if (tail_p.*) |tail| {
            const tl = tail[0];
            if (len + 1 + tl < line.len) {
                line[len] = ' ';
                @memcpy(line[len + 1 .. len + 1 + tl], tail[1 .. 1 + tl]);
                len += 1 + tl;
            }
        }
    }
    line[len] = 0;
    var si: k.STARTUPINFOA = std.mem.zeroes(k.STARTUPINFOA);
    si.cb = @sizeOf(k.STARTUPINFOA);
    var pi: k.PROCESS_INFORMATION = undefined;
    if (threads.CreateProcessA(null, &line, null, null, 0, 0, null, null, &si, &pi) == 0) {
        const e = kern.GetLastError();
        return if (e < 32) e else 2;
    }
    _ = kern.CloseHandle(pi.hThread);
    _ = kern.CloseHandle(pi.hProcess);
    return 33;
}

pub fn GlobalGetAtomNameA(atom: u16, out: ?[*]u8, cap: i32) callconv(cc) UINT {
    return atomNameA(&global_atoms, atom, out, cap);
}

// Every program is for the version ZDOS reports
pub fn GetProcessVersion(_: DWORD) callconv(cc) DWORD {
    return major << 16 | minor;
}

// VERSION CHECKS: a condition (3 bits) for each kind of field, at
// the field bit's place, as ntdll keeps them

const VER_MINORVERSION = 0x01;
const VER_MAJORVERSION = 0x02;
const VER_BUILDNUMBER = 0x04;
const VER_PLATFORMID = 0x08;
const VER_SERVICEPACKMINOR = 0x10;
const VER_SERVICEPACKMAJOR = 0x20;
const VER_SUITENAME = 0x40;
const VER_PRODUCT_TYPE = 0x80;

pub fn VerSetConditionMask(mask: u64, kind: DWORD, cond: u8) callconv(cc) u64 {
    const c: u64 = cond & 7;
    if (c == 0) return mask;
    // the highest bit given counts, as Windows:
    const bits = [_]DWORD{ VER_PRODUCT_TYPE, VER_SUITENAME, VER_SERVICEPACKMAJOR, VER_SERVICEPACKMINOR, VER_PLATFORMID, VER_BUILDNUMBER, VER_MAJORVERSION, VER_MINORVERSION };
    for (bits, 0..) |b, i| {
        if (kind & b != 0) return mask | c << @intCast((7 - i) * 3);
    }
    return mask;
}

fn condOf(mask: u64, bit: u6) u3 {
    return @truncate(mask >> (bit * 3));
}

// v against want: EQUAL 1, GREATER 2, GREATER_EQUAL 3, LESS 4,
// LESS_EQUAL 5, AND 6, OR 7
fn meets(v: u64, want: u64, cond: u3) bool {
    return switch (cond) {
        1 => v == want,
        2 => v > want,
        3 => v >= want,
        4 => v < want,
        5 => v <= want,
        6 => v & want == want,
        7 => v & want != 0,
        else => false,
    };
}

// Against what GetVersionEx reports. Major, minor and the service
// pack compare as one number, with the first condition given
pub fn VerifyVersionInfoW(info: ?*const k.OSVERSIONINFOEXW, kind: DWORD, mask: u64) callconv(cc) BOOL {
    const i = info orelse return kern.failWith(E.INVALID_PARAMETER);
    if (kind == 0 or mask == 0) return kern.failWith(E.INVALID_PARAMETER);
    const fail_old = 1150; // ERROR_OLD_WIN_VERSION
    const ver_bits = VER_MAJORVERSION | VER_MINORVERSION | VER_SERVICEPACKMAJOR | VER_SERVICEPACKMINOR;
    if (kind & ver_bits != 0) {
        const cond = if (kind & VER_MAJORVERSION != 0) condOf(mask, 1) else if (kind & VER_MINORVERSION != 0) condOf(mask, 0) else if (kind & VER_SERVICEPACKMAJOR != 0) condOf(mask, 5) else condOf(mask, 4);
        var have: u64 = 0;
        var want: u64 = 0;
        if (kind & VER_MAJORVERSION != 0) {
            have = major;
            want = i.dwMajorVersion;
        }
        if (kind & VER_MINORVERSION != 0) {
            have = have << 16 | minor;
            want = want << 16 | i.dwMinorVersion;
        }
        if (kind & VER_SERVICEPACKMAJOR != 0) {
            have <<= 16;
            want = want << 16 | i.wServicePackMajor;
        }
        if (kind & VER_SERVICEPACKMINOR != 0) {
            have <<= 16;
            want = want << 16 | i.wServicePackMinor;
        }
        if (!meets(have, want, cond)) return kern.failWith(fail_old);
    }
    if (kind & VER_BUILDNUMBER != 0 and !meets(build, i.dwBuildNumber, condOf(mask, 2))) return kern.failWith(fail_old);
    if (kind & VER_PLATFORMID != 0 and !meets(2, i.dwPlatformId, condOf(mask, 3))) return kern.failWith(fail_old);
    if (kind & VER_SUITENAME != 0 and !meets(0, i.wSuiteMask, condOf(mask, 6))) return kern.failWith(fail_old);
    if (kind & VER_PRODUCT_TYPE != 0 and !meets(1, i.wProductType, condOf(mask, 7))) return kern.failWith(fail_old);
    return 1;
}

pub fn VerifyVersionInfoA(info: ?*const k.OSVERSIONINFOEXA, kind: DWORD, mask: u64) callconv(cc) BOOL {
    const i = info orelse return kern.failWith(E.INVALID_PARAMETER);
    var wi = std.mem.zeroes(k.OSVERSIONINFOEXW);
    wi.dwOSVersionInfoSize = @sizeOf(k.OSVERSIONINFOEXW);
    wi.dwMajorVersion = i.dwMajorVersion;
    wi.dwMinorVersion = i.dwMinorVersion;
    wi.dwBuildNumber = i.dwBuildNumber;
    wi.dwPlatformId = i.dwPlatformId;
    wi.wServicePackMajor = i.wServicePackMajor;
    wi.wServicePackMinor = i.wServicePackMinor;
    wi.wSuiteMask = i.wSuiteMask;
    wi.wProductType = i.wProductType;
    return VerifyVersionInfoW(&wi, kind, mask);
}
