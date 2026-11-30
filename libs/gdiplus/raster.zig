// FILLING: polygons (closed or not, each filled closed) to coverage
// per pixel row, winding or alternate. Anti-aliased: 8 sub-scanlines
// a row, each span's ends exact across; else pixel centres alone.
const std = @import("std");
const zdos = @import("zdos");
const geom = @import("geom.zig");
const a = zdos.allocator;

pub const Box = struct { x0: i32, y0: i32, x1: i32, y1: i32 };

const Edge = struct { x0: f32, y0: f32, x1: f32, y1: f32, dir: i8 };
const Cross = struct { x: f32, dir: i8 };

const subs = 8;

fn lessY(_: void, x: Edge, y: Edge) bool {
    return x.y0 < y.y0;
}

fn lessX(_: void, x: Cross, y: Cross) bool {
    return x.x < y.x;
}

// row[i] is pixel box.x0 + i; the span's ends counted in part
fn addSpan(row: []f32, x0: i32, xa_in: f32, xb_in: f32, weight: f32) void {
    const lo: f32 = @floatFromInt(x0);
    const hi: f32 = lo + @as(f32, @floatFromInt(row.len));
    const xa = std.math.clamp(xa_in, lo, hi);
    const xb = std.math.clamp(xb_in, lo, hi);
    if (xb <= xa) return;
    const ia: usize = @intFromFloat(@floor(xa - lo));
    const ib: usize = @intFromFloat(@floor(xb - lo));
    if (ia == ib) {
        row[ia] += (xb - xa) * weight;
        return;
    }
    row[ia] += (@as(f32, @floatFromInt(ia + 1)) + lo - xa) * weight;
    var k = ia + 1;
    while (k < ib) : (k += 1) row[k] += weight;
    if (ib < row.len) row[ib] += (xb - lo - @as(f32, @floatFromInt(ib))) * weight;
}

// Pixels whose centres are in [xa, xb)
fn addCentres(row: []f32, x0: i32, xa: f32, xb: f32) void {
    const lo: f32 = @floatFromInt(x0);
    const first = @max(@ceil(xa - 0.5 - lo), 0);
    const last = @min(@ceil(xb - 0.5 - lo), @as(f32, @floatFromInt(row.len)));
    if (last <= first) return;
    for (@as(usize, @intFromFloat(first))..@as(usize, @intFromFloat(last))) |k| row[k] = 1;
}

// emit(ctx, y, x, coverage) for each row's covered run in box
pub fn fill(flat: *const geom.Flat, winding: bool, aa: bool, box: Box, ctx: anytype, comptime emit: fn (@TypeOf(ctx), i32, i32, []const f32) void) !void {
    if (box.x1 <= box.x0 or box.y1 <= box.y0) return;
    var edges: std.ArrayListUnmanaged(Edge) = .empty;
    defer edges.deinit(a);
    var ylo: f32 = std.math.inf(f32);
    var yhi: f32 = -std.math.inf(f32);
    for (flat.polys.items) |poly| {
        const pts = poly.pts.items;
        if (pts.len < 2) continue;
        for (pts, 0..) |p, i| {
            const q = pts[(i + 1) % pts.len];
            if (p.Y == q.Y or !std.math.isFinite(p.X + p.Y + q.X + q.Y)) continue;
            const down = p.Y < q.Y;
            try edges.append(a, if (down)
                .{ .x0 = p.X, .y0 = p.Y, .x1 = q.X, .y1 = q.Y, .dir = 1 }
            else
                .{ .x0 = q.X, .y0 = q.Y, .x1 = p.X, .y1 = p.Y, .dir = -1 });
            ylo = @min(ylo, @min(p.Y, q.Y));
            yhi = @max(yhi, @max(p.Y, q.Y));
        }
    }
    if (edges.items.len == 0) return;
    std.mem.sort(Edge, edges.items, {}, lessY);
    const y_first = @max(box.y0, @as(i32, @intFromFloat(@floor(ylo))));
    const y_last = @min(box.y1, @as(i32, @intFromFloat(@ceil(yhi))));
    if (y_last <= y_first) return;
    const width: usize = @intCast(box.x1 - box.x0);
    const row = try a.alloc(f32, width);
    defer a.free(row);
    var active: std.ArrayListUnmanaged(usize) = .empty;
    defer active.deinit(a);
    var cross: std.ArrayListUnmanaged(Cross) = .empty;
    defer cross.deinit(a);
    var next: usize = 0;
    var y = y_first;
    while (y < y_last) : (y += 1) {
        const fy: f32 = @floatFromInt(y);
        // edges reaching this row in; those above it out:
        while (next < edges.items.len and edges.items[next].y0 < fy + 1) : (next += 1) try active.append(a, next);
        var k: usize = 0;
        while (k < active.items.len) {
            if (edges.items[active.items[k]].y1 <= fy) _ = active.swapRemove(k) else k += 1;
        }
        if (active.items.len == 0) continue;
        @memset(row, 0);
        const n: usize = if (aa) subs else 1;
        for (0..n) |s| {
            const ys = if (aa) fy + (@as(f32, @floatFromInt(s)) + 0.5) / @as(f32, subs) else fy + 0.5;
            cross.clearRetainingCapacity();
            for (active.items) |ei| {
                const e = edges.items[ei];
                if (ys < e.y0 or ys >= e.y1) continue;
                const t = (ys - e.y0) / (e.y1 - e.y0);
                try cross.append(a, .{ .x = e.x0 + t * (e.x1 - e.x0), .dir = e.dir });
            }
            std.mem.sort(Cross, cross.items, {}, lessX);
            var wind: i32 = 0;
            var enter: f32 = 0;
            for (cross.items) |c| {
                const was = if (winding) wind != 0 else wind & 1 != 0;
                wind += c.dir;
                const now = if (winding) wind != 0 else wind & 1 != 0;
                if (!was and now) enter = c.x;
                if (was and !now) {
                    if (aa) addSpan(row, box.x0, enter, c.x, 1.0 / @as(f32, subs)) else addCentres(row, box.x0, enter, c.x);
                }
            }
        }
        // covered runs out:
        var i: usize = 0;
        while (i < width) {
            if (row[i] <= 0.001) {
                i += 1;
                continue;
            }
            var j = i;
            while (j < width and row[j] > 0.001) : (j += 1) row[j] = @min(row[j], 1);
            emit(ctx, y, box.x0 + @as(i32, @intCast(i)), row[i..j]);
            i = j;
        }
    }
}
