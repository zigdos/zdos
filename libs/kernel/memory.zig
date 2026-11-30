// MEMORY: heaps, Local and Global blocks (fixed: a handle is the block),
// and VirtualAlloc's regions. Blocks carry their size before them;
// regions are committed at once (ZDOS maps no pages lazily).
const std = @import("std");
const abi = @import("abi");
const kern = @import("../kernel.zig");
const k = @import("zdos").kernel_api;
const cc = kern.cc;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;

fn M() *const abi.MemoryApi {
    return kern.api().memory;
}

// A BLOCK: 16 bytes before it, its size first
const header = 16;

fn block(p: *anyopaque) *usize {
    return @ptrFromInt(@intFromPtr(p) - header);
}

pub fn alloc(size: usize, zero: bool) ?*anyopaque {
    const raw = M().alloc(size + header) orelse {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    @as(*usize, @ptrCast(raw)).* = size;
    const p = raw + header;
    if (zero) @memset(p[0..size], 0);
    return p;
}

pub fn free(p: ?*anyopaque) void {
    const q = p orelse return;
    M().free(@ptrCast(@alignCast(block(q))));
}

pub fn sizeOf(p: *const anyopaque) usize {
    return block(@constCast(p)).*;
}

pub fn realloc(p: ?*anyopaque, size: usize, zero: bool, in_place: bool) ?*anyopaque {
    const q = p orelse return alloc(size, zero);
    const old = sizeOf(q);
    if (size <= old) {
        block(q).* = size;
        return q;
    }
    if (in_place) {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    }
    const n = alloc(size, false) orelse return null;
    const src: [*]const u8 = @ptrCast(q);
    const dst: [*]u8 = @ptrCast(n);
    @memcpy(dst[0..old], src[0..old]);
    if (zero) @memset(dst[old..size], 0);
    free(q);
    return n;
}

// HEAPS: all one (ZDOS's); a heap's handle only names it
const process_heap: HANDLE = 0x00150000;
var next_heap: HANDLE = 0x00160000;

const HEAP_ZERO_MEMORY: DWORD = 0x08;
const HEAP_REALLOC_IN_PLACE_ONLY: DWORD = 0x10;

pub fn HeapCreate(_: DWORD, _: usize, _: usize) callconv(cc) HANDLE {
    next_heap += 0x10000;
    return next_heap;
}

pub fn HeapDestroy(_: HANDLE) callconv(cc) BOOL {
    return 1;
}

pub fn GetProcessHeap() callconv(cc) HANDLE {
    return process_heap;
}

pub fn HeapAlloc(_: HANDLE, flags: DWORD, size: usize) callconv(cc) ?*anyopaque {
    return alloc(size, flags & HEAP_ZERO_MEMORY != 0);
}

pub fn HeapReAlloc(_: HANDLE, flags: DWORD, p: ?*anyopaque, size: usize) callconv(cc) ?*anyopaque {
    if (p == null) {
        kern.setError(E.INVALID_PARAMETER);
        return null;
    }
    return realloc(p, size, flags & HEAP_ZERO_MEMORY != 0, flags & HEAP_REALLOC_IN_PLACE_ONLY != 0);
}

pub fn HeapFree(_: HANDLE, _: DWORD, p: ?*anyopaque) callconv(cc) BOOL {
    free(p);
    return 1;
}

pub fn HeapSize(_: HANDLE, _: DWORD, p: ?*const anyopaque) callconv(cc) usize {
    return sizeOf(p orelse return std.math.maxInt(usize));
}

pub fn HeapValidate(_: HANDLE, _: DWORD, _: ?*const anyopaque) callconv(cc) BOOL {
    return 1;
}

// HeapCompatibilityInformation: 2, the low-fragmentation heap
pub fn HeapQueryInformation(_: HANDLE, class: i32, out: ?*anyopaque, len: usize, got: ?*usize) callconv(cc) BOOL {
    if (class != 0) return kern.failWith(E.INVALID_PARAMETER);
    if (got) |g| g.* = 4;
    if (out == null or len < 4) return kern.failWith(E.INSUFFICIENT_BUFFER);
    @as(*align(1) u32, @ptrCast(out.?)).* = 2;
    return 1;
}

pub fn HeapSetInformation(_: HANDLE, _: i32, _: ?*anyopaque, _: usize) callconv(cc) BOOL {
    return 1;
}

// LOCAL AND GLOBAL: fixed blocks (LMEM_MOVEABLE alike)
const LMEM_ZEROINIT: u32 = 0x40;

pub fn LocalAlloc(flags: u32, size: usize) callconv(cc) HANDLE {
    return @intFromPtr(alloc(size, flags & LMEM_ZEROINIT != 0));
}

pub fn LocalReAlloc(h: HANDLE, size: usize, flags: u32) callconv(cc) HANDLE {
    return @intFromPtr(realloc(@ptrFromInt(h), size, flags & LMEM_ZEROINIT != 0, false));
}

pub fn LocalFree(h: HANDLE) callconv(cc) HANDLE {
    free(@ptrFromInt(h));
    return 0;
}

pub fn LocalSize(h: HANDLE) callconv(cc) usize {
    if (h == 0) return 0;
    return sizeOf(@ptrFromInt(h));
}

pub fn LocalLock(h: HANDLE) callconv(cc) ?*anyopaque {
    return @ptrFromInt(h);
}

pub fn LocalUnlock(_: HANDLE) callconv(cc) BOOL {
    return 0; // not locked any more
}

pub fn GlobalAlloc(flags: u32, size: usize) callconv(cc) HANDLE {
    return LocalAlloc(flags, size);
}

pub fn GlobalReAlloc(h: HANDLE, size: usize, flags: u32) callconv(cc) HANDLE {
    return LocalReAlloc(h, size, flags);
}

pub fn GlobalFree(h: HANDLE) callconv(cc) HANDLE {
    return LocalFree(h);
}

pub fn GlobalSize(h: HANDLE) callconv(cc) usize {
    return LocalSize(h);
}

pub fn GlobalLock(h: HANDLE) callconv(cc) ?*anyopaque {
    return LocalLock(h);
}

pub fn GlobalUnlock(h: HANDLE) callconv(cc) BOOL {
    return LocalUnlock(h);
}

// VIRTUAL MEMORY: a region is reserved and committed at once,
// zeroed and page aligned; committing in it gives the address. What
// it reports is by region, not page: reserved until a commit in it,
// then that commit's protection

const page = 4096;
const MEM_COMMIT: DWORD = 0x1000;
const MEM_RESERVE: DWORD = 0x2000;
const MEM_RELEASE: DWORD = 0x8000;
const MEM_PRIVATE: DWORD = 0x20000;
const PAGE_READWRITE: DWORD = 0x04;

const Region = struct {
    base: usize,
    size: usize,
    raw: [*]align(16) u8,
    protect: DWORD, // as committed (VirtualProtect's since)
    first: DWORD, // as allocated (AllocationProtect)
    committed: bool,
};

var lock: kern.Lock = .{};
var regions: std.ArrayListUnmanaged(Region) = .empty;

fn regionAt(addr: usize) ?*Region {
    for (regions.items) |*r| {
        if (addr >= r.base and addr < r.base + r.size) return r;
    }
    return null;
}

pub fn VirtualAlloc(at: ?*anyopaque, size_in: usize, kind: DWORD, protect: DWORD) callconv(cc) ?*anyopaque {
    if (size_in == 0 or kind & (MEM_COMMIT | MEM_RESERVE) == 0) {
        kern.setError(E.INVALID_PARAMETER);
        return null;
    }
    lock.take();
    defer lock.give();
    if (at) |p| {
        // committing in a reserved region: there already:
        if (regionAt(@intFromPtr(p))) |r| {
            if (kind & MEM_COMMIT != 0) {
                r.committed = true;
                r.protect = protect;
            }
            return @ptrFromInt(@intFromPtr(p) & ~@as(usize, page - 1));
        }
        // a region at a chosen address: not here (no address space of its own):
        if (kind & MEM_RESERVE != 0) {
            kern.setError(487); // ERROR_INVALID_ADDRESS
            return null;
        }
        kern.setError(487);
        return null;
    }
    const size = std.mem.alignForward(usize, size_in, page);
    const raw = M().alloc(size + page) orelse {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    const base = std.mem.alignForward(usize, @intFromPtr(raw), page);
    const mem: [*]u8 = @ptrFromInt(base);
    @memset(mem[0..size], 0);
    regions.append(kern.a, .{ .base = base, .size = size, .raw = raw, .protect = protect, .first = protect, .committed = kind & MEM_COMMIT != 0 }) catch {
        M().free(raw);
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    return mem;
}

// MEM_RELEASE frees the region; MEM_DECOMMIT keeps it
pub fn VirtualFree(p: ?*anyopaque, _: usize, kind: DWORD) callconv(cc) BOOL {
    const addr = @intFromPtr(p orelse return kern.failWith(E.INVALID_PARAMETER));
    lock.take();
    defer lock.give();
    for (regions.items, 0..) |r, i| if (r.base == addr or (kind & MEM_RELEASE == 0 and addr >= r.base and addr < r.base + r.size)) {
        if (kind & MEM_RELEASE == 0) return 1;
        _ = regions.swapRemove(i);
        M().free(r.raw);
        return 1;
    };
    return kern.failWith(487);
}

// No page protection: the old one told, the new one kept for VirtualQuery
pub fn VirtualProtect(p: ?*anyopaque, _: usize, protect: DWORD, old: *DWORD) callconv(cc) BOOL {
    lock.take();
    defer lock.give();
    if (p) |q| if (regionAt(@intFromPtr(q))) |r| {
        old.* = r.protect;
        r.protect = protect;
        return 1;
    };
    old.* = PAGE_READWRITE;
    return 1;
}

pub fn VirtualQuery(p: ?*const anyopaque, out: *k.MEMORY_BASIC_INFORMATION, len: usize) callconv(cc) usize {
    if (len < @sizeOf(k.MEMORY_BASIC_INFORMATION)) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    const addr = @intFromPtr(p);
    lock.take();
    defer lock.give();
    if (regionAt(addr)) |r| {
        out.* = .{ .BaseAddress = addr & ~@as(usize, page - 1), .AllocationBase = r.base, .AllocationProtect = r.first, .RegionSize = r.base + r.size - (addr & ~@as(usize, page - 1)), .State = if (r.committed) MEM_COMMIT else MEM_RESERVE, .Protect = if (r.committed) r.protect else 0, .Type = MEM_PRIVATE };
    } else {
        // other memory (the heap, the program): read-write, one page told:
        out.* = .{ .BaseAddress = addr & ~@as(usize, page - 1), .AllocationBase = addr & ~@as(usize, page - 1), .AllocationProtect = PAGE_READWRITE, .RegionSize = page, .State = MEM_COMMIT, .Protect = PAGE_READWRITE, .Type = MEM_PRIVATE };
    }
    return @sizeOf(k.MEMORY_BASIC_INFORMATION);
}

fn info() abi.SystemInfo {
    var s: abi.SystemInfo = undefined;
    kern.api().programs.system_info(&s);
    return s;
}

pub fn GlobalMemoryStatus(out: *k.MEMORYSTATUS) callconv(cc) void {
    const s = info();
    const max = std.math.maxInt(usize);
    const total: usize = @intCast(@min(s.total_memory, max));
    const free_now: usize = @intCast(@min(s.free_memory, max));
    out.* = .{
        .dwLength = @sizeOf(k.MEMORYSTATUS),
        .dwMemoryLoad = if (s.total_memory == 0) 0 else @intCast(100 - s.free_memory * 100 / s.total_memory),
        .dwTotalPhys = total,
        .dwAvailPhys = free_now,
        .dwTotalPageFile = total,
        .dwAvailPageFile = free_now,
        .dwTotalVirtual = total,
        .dwAvailVirtual = free_now,
    };
}

pub fn GlobalMemoryStatusEx(out: *k.MEMORYSTATUSEX) callconv(cc) BOOL {
    const s = info();
    out.* = .{
        .dwLength = @sizeOf(k.MEMORYSTATUSEX),
        .dwMemoryLoad = if (s.total_memory == 0) 0 else @intCast(100 - s.free_memory * 100 / s.total_memory),
        .ullTotalPhys = s.total_memory,
        .ullAvailPhys = s.free_memory,
        .ullTotalPageFile = s.total_memory,
        .ullAvailPageFile = s.free_memory,
        .ullTotalVirtual = s.total_memory,
        .ullAvailVirtual = s.free_memory,
        .ullAvailExtendedVirtual = 0,
    };
    return 1;
}

// No large pages
pub fn GetLargePageMinimum() callconv(cc) usize {
    return 0;
}

// ANOTHER PROCESS'S MEMORY: one address space; only the program's own
// (the current process, -1) is reached

fn own(h: HANDLE) bool {
    return h == kern.current_process or h == @import("threads.zig").GetCurrentProcessId();
}

pub fn VirtualAllocEx(h: HANDLE, at: ?*anyopaque, size: usize, kind: DWORD, protect: DWORD) callconv(cc) ?*anyopaque {
    if (!own(h)) {
        kern.setError(E.ACCESS_DENIED);
        return null;
    }
    return VirtualAlloc(at, size, kind, protect);
}

pub fn VirtualFreeEx(h: HANDLE, p: ?*anyopaque, size: usize, kind: DWORD) callconv(cc) BOOL {
    if (!own(h)) return kern.failWith(E.ACCESS_DENIED);
    return VirtualFree(p, size, kind);
}

pub fn ReadProcessMemory(h: HANDLE, from: ?*const anyopaque, to: ?*anyopaque, n: usize, done: ?*usize) callconv(cc) BOOL {
    if (done) |d| d.* = 0;
    if (!own(h)) return kern.failWith(E.ACCESS_DENIED);
    const s: [*]const u8 = @ptrCast(from orelse return kern.failWith(E.INVALID_PARAMETER));
    const d: [*]u8 = @ptrCast(to orelse return kern.failWith(E.INVALID_PARAMETER));
    if (@intFromPtr(d) < @intFromPtr(s)) std.mem.copyForwards(u8, d[0..n], s[0..n]) else std.mem.copyBackwards(u8, d[0..n], s[0..n]);
    if (done) |p| p.* = n;
    return 1;
}

pub fn WriteProcessMemory(h: HANDLE, to: ?*anyopaque, from: ?*const anyopaque, n: usize, done: ?*usize) callconv(cc) BOOL {
    return ReadProcessMemory(h, from, to, n, done);
}

pub fn FlushInstructionCache(_: HANDLE, _: ?*const anyopaque, _: usize) callconv(cc) BOOL {
    return 1;
}

// Locked in memory: ZDOS never pages a program's memory out, so
// any memory is; the range must be the program's
pub fn VirtualLock(p: ?*anyopaque, size: usize) callconv(cc) BOOL {
    if (p == null or size == 0) return kern.failWith(E.INVALID_PARAMETER);
    return 1;
}

pub fn VirtualUnlock(p: ?*anyopaque, size: usize) callconv(cc) BOOL {
    if (p == null or size == 0) return kern.failWith(E.INVALID_PARAMETER);
    return 1;
}

// A global block's handle is its address:
pub fn GlobalHandle(p: ?*const anyopaque) callconv(cc) HANDLE {
    return @intFromPtr(p);
}

// Nothing is locked or discarded; GMEM_INVALID_HANDLE for none
pub fn GlobalFlags(h: HANDLE) callconv(cc) u32 {
    return if (h == 0) 0x8000 else 0;
}
