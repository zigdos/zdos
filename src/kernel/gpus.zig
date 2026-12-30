// The GPUs drivers registered: their tables for programs
// (abi.GpuApi), and what programs leave behind freed
const std = @import("std");
const platform = @import("../platform.zig");
const gpu = @import("gpu.zig");
const api = @import("api.zig");

const max_gpus = 4;
var gpus: [max_gpus]*const gpu.Gpu = undefined;
var gpu_count: u32 = 0;

const Client = struct { program: ?*api.Program = null, index: u32 = 0, id: u32 = 0 };
var clients: [64]Client = @splat(.{});

pub fn register(g: *const gpu.Gpu) bool {
    if (gpu_count == max_gpus) return false;
    gpus[gpu_count] = g;
    gpu_count += 1;
    if (g.features & gpu.Feature.screen != 0 and @hasDecl(platform.graphics, "adopt")) platform.graphics.adopt(g);
    return true;
}

// REFRESH= of SYSTEM.CFG; false: no driver has that rate
pub fn startRate(value: []const u8) bool {
    const hz = std.fmt.parseInt(u32, std.mem.trim(u8, value, " \t"), 10) catch return false;
    for (gpus[0..gpu_count]) |g| {
        if (g.features & gpu.Feature.rates != 0 and g.set_rate.?(g.ctx, hz)) return true;
    }
    return false;
}

pub fn count() u32 {
    return gpu_count;
}

pub fn get(index: u32) ?*const gpu.Gpu {
    return if (index < gpu_count) gpus[index] else null;
}

// A client of GPU index for p, closed at its end; 0: no more
pub fn open(p: *api.Program, index: u32) u32 {
    const g = get(index) orelse return 0;
    const c = for (&clients) |*c| {
        if (c.program == null) break c;
    } else return 0;
    const id = g.open(g.ctx);
    if (id == 0) return 0;
    c.* = .{ .program = p, .index = index, .id = id };
    return id;
}

pub fn close(p: *api.Program, index: u32, id: u32) void {
    for (&clients) |*c| {
        if (c.program == p and c.index == index and c.id == id) end(c);
    }
}

pub fn programEnded(p: *api.Program) void {
    for (&clients) |*c| {
        if (c.program == p) end(c);
    }
}

fn end(c: *Client) void {
    const g = gpus[c.index];
    g.close(g.ctx, c.id);
    c.* = .{};
}
