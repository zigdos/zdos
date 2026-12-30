// The display's refreshes, and video memory nobody else may write to
const zdos = @import("../zdos/zdos.zig");
const gpu = @import("drv").gpu;
const print = @import("report.zig").print;

// The rows of 200 ms go up, as fast as the period says
pub fn refreshes(g: *const gpu.Gpu) u32 {
    if (g.features & gpu.Feature.beam == 0) {
        print("--   refreshes: the display doesn't tell\n", .{});
        return 0;
    }
    var b: gpu.Beam = .{};
    var ok = g.beam.?(g.ctx, &b);
    var before = b.row;
    var rows: u64 = 0;
    const from = zdos.nanos();
    while (zdos.nanos() - from < 200_000_000) {
        ok = g.beam.?(g.ctx, &b) and ok;
        rows += (b.row + b.rows - before) % b.rows;
        before = b.row;
    }
    const time = zdos.nanos() - from;
    const period = time * b.rows / @max(rows, 1) / 1000;
    ok = ok and @max(period, b.period) - @min(period, b.period) < b.period / 20;
    print("{s} refreshes: {d} us, the driver says {d}; {d} of {d} rows\n", .{ if (ok) "ok  " else "FAIL", period, b.period, b.height, b.rows });
    return @intFromBool(!ok);
}

const side = 1024;
var pixels: [side * side]u32 = undefined;
var blocks: [384]u32 = undefined;

fn pattern(block: usize, i: usize) u32 {
    return @truncate((block * side * side + i) *% 0x9E3779B1);
}

pub fn memory(g: *const gpu.Gpu) u32 {
    const client = g.open(g.ctx);
    defer g.close(g.ctx, client);
    const whole: gpu.Box = .{ .w = side, .h = side };
    const info: gpu.TextureInfo = .{ .format = .bgra8, .width = side, .height = side, .target = 1 };
    const most: usize = if (g.features & gpu.Feature.beam != 0) blocks.len else 16;
    var n: usize = 0;
    while (n < most) : (n += 1) {
        blocks[n] = g.texture(g.ctx, client, &info);
        if (blocks[n] == 0) break;
        for (&pixels, 0..) |*p, i| p.* = pattern(n, i);
        if (!g.texture_write(g.ctx, blocks[n], &whole, @ptrCast(&pixels), side * 4)) break;
    }
    _ = g.finish(g.ctx);
    zdos.sleep(3000);
    var bad: usize = 0;
    var shown: u32 = 0;
    for (blocks[0..n], 0..) |x, k| {
        if (!g.texture_read(g.ctx, x, &whole, @ptrCast(&pixels), side * 4)) {
            print("FAIL memory: block {d} can't be read\n", .{k});
            return 1;
        }
        var wrong: usize = 0;
        var at: usize = 0;
        for (&pixels, 0..) |p, i| if (p != pattern(k, i)) {
            if (wrong == 0) at = i;
            wrong += 1;
        };
        bad += wrong;
        if (wrong == 0 or shown == 16) continue;
        shown += 1;
        print("  block {d}: {d} words changed, the first at {x}: {x:0>8}\n", .{ k, wrong, at * 4, pixels[at] });
    }
    print("{s} memory: {d} of {d} MB changed by others: {d} words\n", .{ if (bad == 0) "ok  " else "FAIL", shown * 4, n * 4, bad });
    return @intFromBool(bad != 0);
}
