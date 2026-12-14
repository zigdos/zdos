// The library object and allocation through its FT_Memory
const std = @import("std");
const t = @import("types.zig");
const sys = @import("root").sys;

pub const Library = struct {
    memory: *t.Memory,
    own: t.Memory,
    refs: usize = 1,
    lcd: [5]u8 = .{ 0x08, 0x4D, 0x56, 0x4D, 0x08 },
    lcd_on: bool = true,
    darken: bool = false,
    spread: u32 = 8,
    faces: ?*anyopaque = null,
    // "ot-svg": the SVG renderer of the program, its state once started
    svg_hooks: ?t.SvgHooks = null,
    svg_state: ?*anyopaque = null,
    svg_loaded: bool = false,

    pub fn gpa(self: *Library) std.mem.Allocator {
        return allocator(self.memory);
    }
};

pub fn lib(p: *anyopaque) *Library {
    return @ptrCast(@alignCast(p));
}

fn sysAlloc(_: *t.Memory, size: c_long) callconv(.c) ?*anyopaque {
    if (size <= 0) return null;
    return @ptrCast(sys.alloc(@intCast(size)));
}

fn sysFree(_: *t.Memory, p: ?*anyopaque) callconv(.c) void {
    if (p) |b| sys.free(@ptrCast(b));
}

fn sysRealloc(m: *t.Memory, cur: c_long, new: c_long, p: ?*anyopaque) callconv(.c) ?*anyopaque {
    const n = sysAlloc(m, new) orelse return null;
    if (p) |old| {
        const k: usize = @intCast(@max(0, @min(cur, new)));
        @memcpy(@as([*]u8, @ptrCast(n))[0..k], @as([*]const u8, @ptrCast(old))[0..k]);
        sysFree(m, old);
    }
    return n;
}

pub const sys_memory: t.Memory = .{ .user = null, .alloc = sysAlloc, .free = sysFree, .realloc = sysRealloc };

pub fn newLibrary(memory: ?*t.Memory) ?*Library {
    const m = memory orelse {
        const raw = sys.alloc(@sizeOf(Library)) orelse return null;
        const l: *Library = @ptrCast(@alignCast(raw));
        l.* = .{ .memory = undefined, .own = sys_memory };
        l.memory = &l.own;
        return l;
    };
    const raw = m.alloc(m, @sizeOf(Library)) orelse return null;
    const l: *Library = @ptrCast(@alignCast(raw));
    l.* = .{ .memory = m, .own = sys_memory };
    return l;
}

pub fn freeLibrary(l: *Library) void {
    if (l.memory == &l.own) sys.free(@ptrCast(l)) else l.memory.free(l.memory, l);
}

pub fn allocator(m: *t.Memory) std.mem.Allocator {
    return .{ .ptr = m, .vtable = &vtable };
}

const vtable: std.mem.Allocator.VTable = .{
    .alloc = vAlloc,
    .resize = std.mem.Allocator.noResize,
    .remap = std.mem.Allocator.noRemap,
    .free = vFree,
};

fn vAlloc(p: *anyopaque, len: usize, a: std.mem.Alignment, _: usize) ?[*]u8 {
    if (a.toByteUnits() > 16) return null;
    const m: *t.Memory = @ptrCast(@alignCast(p));
    return @ptrCast(m.alloc(m, @intCast(@max(len, 1))));
}

fn vFree(p: *anyopaque, b: []u8, _: std.mem.Alignment, _: usize) void {
    const m: *t.Memory = @ptrCast(@alignCast(p));
    m.free(m, b.ptr);
}

// Zeroed:
pub fn create(m: *t.Memory, comptime T: type) ?*T {
    const p = allocator(m).create(T) catch return null;
    @memset(std.mem.asBytes(p), 0);
    return p;
}

pub fn alloc(m: *t.Memory, comptime T: type, n: usize) ?[]T {
    const s = allocator(m).alloc(T, n) catch return null;
    @memset(std.mem.sliceAsBytes(s), 0);
    return s;
}

pub fn free(m: *t.Memory, p: anytype) void {
    const info = @typeInfo(@TypeOf(p));
    if (info == .optional) {
        if (p) |q| free(m, q);
    } else if (info.pointer.size == .slice) {
        if (p.len != 0) m.free(m, @ptrCast(@constCast(p.ptr)));
    } else m.free(m, @ptrCast(@constCast(p)));
}
