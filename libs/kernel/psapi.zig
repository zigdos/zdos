// PSAPI (KERNEL32's K32 forms): this process's modules, its memory
// as resident, the system's numbers. Another process's: refused.
const std = @import("std");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const program = @import("program.zig");
const threads = @import("threads.zig");
const memory = @import("memory.zig");
const teb = @import("teb.zig");
const abi = @import("abi");
const cc = kern.cc;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const PV = ?*anyopaque;

fn own(h: HANDLE) bool {
    if (h == kern.current_process or threads.GetProcessId(h) == threads.GetCurrentProcessId()) return true;
    kern.setError(E.ACCESS_DENIED);
    return false;
}

pub fn K32EnumProcessModules(h: HANDLE, out: ?[*]HANDLE, cb: DWORD, need: ?*DWORD) callconv(cc) BOOL {
    if (!own(h)) return 0;
    const n_out = cb / @sizeOf(HANDLE);
    var buf: [kern.max_path]u8 = undefined;
    var i: usize = 0;
    while (program.moduleAt(i, &buf)) |m| : (i += 1) {
        if (out != null and i < n_out) out.?[i] = m.handle;
    }
    if (need) |p| p.* = @intCast(i * @sizeOf(HANDLE));
    return 1;
}

// A module's image: the program's PE image, or a library's header
fn baseOf(m: HANDLE) usize {
    if (m == 0 or m == program.program_module) return teb.image_base;
    return m;
}

fn peField(base: usize, at: usize) u32 {
    if (base == 0) return 0;
    const p: [*]const u8 = @ptrFromInt(base);
    if (p[0] != 'M' or p[1] != 'Z') return 0;
    const pe = std.mem.readInt(u32, p[0x3C..0x40], .little);
    if (pe == 0 or pe > 0x1000) return 0;
    // the optional header's field at:
    return std.mem.readInt(u32, p[pe + 24 + at ..][0..4], .little);
}

const ModuleInfo = zdos.kernel_api.MODULEINFO;

pub fn K32GetModuleInformation(h: HANDLE, m: HANDLE, out: ?*ModuleInfo, cb: DWORD) callconv(cc) BOOL {
    if (!own(h)) return 0;
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    if (cb < @sizeOf(ModuleInfo)) return kern.failWith(E.INSUFFICIENT_BUFFER);
    const base = baseOf(m);
    if (base == 0) return kern.failWith(E.INVALID_HANDLE);
    const size = peField(base, 56); // SizeOfImage
    const entry = peField(base, 16); // AddressOfEntryPoint
    o.* = .{ .base = base, .size = if (size == 0) 0x1000 else size, .entry = if (entry == 0) 0 else base + entry };
    return 1;
}

pub fn K32GetModuleFileNameExW(h: HANDLE, m: HANDLE, out: ?[*]u16, cap: DWORD) callconv(cc) DWORD {
    if (!own(h)) return 0;
    return program.GetModuleFileNameW(if (m == 0) program.program_module else m, out, cap);
}

// The name past the path's last \
pub fn K32GetModuleBaseNameW(h: HANDLE, m: HANDLE, out: ?[*]u16, cap: DWORD) callconv(cc) DWORD {
    if (!own(h)) return 0;
    var w: [kern.max_path]u16 = undefined;
    const n = program.GetModuleFileNameW(if (m == 0) program.program_module else m, &w, w.len);
    if (n == 0) return 0;
    var i: usize = n;
    while (i > 0 and w[i - 1] != '\\' and w[i - 1] != '/') i -= 1;
    const o = out orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    if (cap == 0) return 0;
    const len = @min(n - i, cap - 1);
    @memcpy(o[0..len], w[i .. i + len]);
    o[len] = 0;
    return @intCast(len);
}

// An address in a module's image: that file, by NT's device name
// (\Device\HarddiskVolume1\...)
pub fn K32GetMappedFileNameW(h: HANDLE, addr: PV, out: ?[*]u16, cap: DWORD) callconv(cc) DWORD {
    if (!own(h)) return 0;
    const at = @intFromPtr(addr);
    var buf: [kern.max_path]u8 = undefined;
    var i: usize = 0;
    while (program.moduleAt(i, &buf)) |m| : (i += 1) {
        const base = baseOf(m.handle);
        const size = peField(base, 56);
        if (base == 0 or at < base or at >= base + @max(size, 0x1000)) continue;
        var nt: [kern.max_path + 32]u8 = undefined;
        const path = if (m.path.len > 2 and m.path[1] == ':') m.path[2..] else m.path;
        const s = std.fmt.bufPrint(&nt, "\\Device\\HarddiskVolume1{s}", .{path}) catch return 0;
        const o = out orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
        if (cap == 0) return 0;
        var w: [kern.max_path + 32]u16 = undefined;
        const n = zdos.win32.toWide(s, &w);
        const len = @min(n, cap - 1);
        @memcpy(o[0..len], w[0..len]);
        o[len] = 0;
        return @intCast(len);
    }
    return @intCast(kern.failWith(1006)); // ERROR_FILE_INVALID
}

// Every page resident, read-write (no paging out)
pub fn K32QueryWorkingSetEx(h: HANDLE, buf: PV, cb: DWORD) callconv(cc) BOOL {
    if (!own(h)) return 0;
    const p: [*]usize = @ptrCast(@alignCast(buf orelse return kern.failWith(E.INVALID_PARAMETER)));
    const n = cb / (2 * @sizeOf(usize));
    // Valid, Win32Protection PAGE_READWRITE, ShareCount 1:
    for (0..n) |i| p[2 * i + 1] = 1 | (4 << 1) | (1 << 12);
    return 1;
}

pub fn K32GetPerformanceInfo(out: PV, cb: DWORD) callconv(cc) BOOL {
    const o: [*]u8 = @ptrCast(out orelse return kern.failWith(E.INVALID_PARAMETER));
    const p = @sizeOf(usize);
    const size = std.mem.alignForward(usize, p + 10 * p + 12, p);
    if (cb < size) return kern.failWith(E.BAD_LENGTH);
    @memset(o[0..size], 0);
    var s: abi.SystemInfo = undefined;
    kern.api().programs.system_info(&s);
    const page = 4096;
    const total: usize = @intCast(@min(s.total_memory / page, std.math.maxInt(usize)));
    const free: usize = @intCast(@min(s.free_memory / page, std.math.maxInt(usize)));
    std.mem.writeInt(u32, o[0..4], @intCast(size), .little);
    const fields = [10]usize{ total - free, total, total - free, total, free, 0, 0, 0, 0, page };
    for (fields, 0..) |v, i| std.mem.writeInt(usize, o[p + i * p ..][0..p], v, .little);
    std.mem.writeInt(u32, o[p + 10 * p ..][0..4], kern.handleCount(), .little);
    std.mem.writeInt(u32, o[p + 10 * p + 4 ..][0..4], 1, .little);
    std.mem.writeInt(u32, o[p + 10 * p + 8 ..][0..4], 1, .little);
    return 1;
}
