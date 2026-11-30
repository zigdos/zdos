// REGIONS: a base (infinite, empty, a rectangle, a path) and the
// shapes combined with it, in world space; made pixels (the GDI core's
// rectangle lists) through a matrix when used
const std = @import("std");
const zdos = @import("zdos");
const T = zdos.gdiplus_api;
const geom = @import("geom.zig");
const raster = @import("raster.zig");
const a = zdos.allocator;
const Pixels = zdos.gdi.Region;
const Rect = zdos.gdi.Rect;

// CombineMode
pub const replace: i32 = 0;
pub const intersect: i32 = 1;
pub const union_: i32 = 2;
pub const xor: i32 = 3;
pub const exclude: i32 = 4;
pub const complement: i32 = 5;

pub const Shape = union(enum) {
    infinite,
    empty,
    rect: T.RectF,
    path: geom.Path,
};

const Step = struct { mode: i32, shape: Shape };

pub const Region = struct {
    steps: std.ArrayListUnmanaged(Step) = .empty, // the first: replace

    pub fn init(s: Shape) !Region {
        var r: Region = .{};
        try r.steps.append(a, .{ .mode = replace, .shape = s });
        return r;
    }

    pub fn deinit(r: *Region) void {
        for (r.steps.items) |*s| switch (s.shape) {
            .path => |*p| p.deinit(),
            else => {},
        };
        r.steps.deinit(a);
    }

    pub fn clone(r: *const Region) !Region {
        var c: Region = .{};
        errdefer c.deinit();
        for (r.steps.items) |s| try c.steps.append(a, .{ .mode = s.mode, .shape = switch (s.shape) {
            .path => |p| .{ .path = try p.clone() },
            else => s.shape,
        } });
        return c;
    }

    pub fn set(r: *Region, s: Shape) !void {
        r.deinit();
        r.* = try init(s);
    }

    pub fn combine(r: *Region, mode: i32, s: Shape) !void {
        if (mode == replace) return r.set(s);
        try r.steps.append(a, .{ .mode = mode, .shape = s });
    }

    pub fn combineRegion(r: *Region, mode: i32, o: *const Region) !void {
        // another region: its pixels at the identity, as a path of
        // rectangles (exact for what regions usually hold)
        var px = try o.pixels(.{}, everything);
        defer px.deinit();
        var p: geom.Path = .{};
        errdefer p.deinit();
        for (px.items()) |q| try p.addRect(@floatFromInt(q.left), @floatFromInt(q.top), @floatFromInt(q.right - q.left), @floatFromInt(q.bottom - q.top));
        p.winding = true;
        try r.combine(mode, if (px.isEmpty()) .empty else .{ .path = p });
    }

    // Every shape through m (rectangles become paths when m turns)
    pub fn transform(r: *Region, m: geom.Matrix) !void {
        for (r.steps.items) |*s| switch (s.shape) {
            .rect => |q| {
                if (m.m[1] == 0 and m.m[2] == 0) {
                    const p0 = m.apply(.{ .X = q.X, .Y = q.Y });
                    const p1 = m.apply(.{ .X = q.X + q.Width, .Y = q.Y + q.Height });
                    s.shape = .{ .rect = .{ .X = @min(p0.X, p1.X), .Y = @min(p0.Y, p1.Y), .Width = @abs(p1.X - p0.X), .Height = @abs(p1.Y - p0.Y) } };
                } else {
                    var p: geom.Path = .{};
                    try p.addRect(q.X, q.Y, q.Width, q.Height);
                    p.transform(m);
                    s.shape = .{ .path = p };
                }
            },
            .path => |*p| p.transform(m),
            else => {},
        };
    }

    // Its pixels through m, within box
    pub fn pixels(r: *const Region, m: geom.Matrix, box: Rect) !Pixels {
        var out = Pixels.init(a);
        errdefer out.deinit();
        for (r.steps.items) |s| {
            var px = try shapePixels(s.shape, m, box);
            defer px.deinit();
            try apply(&out, s.mode, &px, box);
        }
        return out;
    }

    pub fn isInfinite(r: *const Region) bool {
        return r.steps.items.len == 1 and r.steps.items[0].shape == .infinite;
    }
};

pub const everything: Rect = .{ .left = -(1 << 22), .top = -(1 << 22), .right = 1 << 22, .bottom = 1 << 22 };

fn shapePixels(s: Shape, m: geom.Matrix, box: Rect) !Pixels {
    var out = Pixels.init(a);
    errdefer out.deinit();
    switch (s) {
        .empty => {},
        .infinite => try out.set(box),
        .rect => |q| {
            if (m.m[1] == 0 and m.m[2] == 0) {
                const p0 = m.apply(.{ .X = q.X, .Y = q.Y });
                const p1 = m.apply(.{ .X = q.X + q.Width, .Y = q.Y + q.Height });
                const rr: Rect = .{
                    .left = @intFromFloat(@round(@min(p0.X, p1.X))),
                    .top = @intFromFloat(@round(@min(p0.Y, p1.Y))),
                    .right = @intFromFloat(@round(@max(p0.X, p1.X))),
                    .bottom = @intFromFloat(@round(@max(p0.Y, p1.Y))),
                };
                const c = rr.intersect(box);
                if (!c.isEmpty()) try out.set(c);
            } else {
                var p: geom.Path = .{};
                defer p.deinit();
                try p.addRect(q.X, q.Y, q.Width, q.Height);
                try pathPixels(&out, &p, m, box);
            }
        },
        .path => |p| try pathPixels(&out, &p, m, box),
    }
    return out;
}

const Collect = struct { out: *Pixels };

fn collect(c: Collect, y: i32, x: i32, cov: []const f32) void {
    c.out.add(.{ .left = x, .top = y, .right = x + @as(i32, @intCast(cov.len)), .bottom = y + 1 }) catch {};
}

fn pathPixels(out: *Pixels, p: *const geom.Path, m: geom.Matrix, box: Rect) !void {
    var f = try geom.flatten(p, m, 0.25);
    defer f.deinit();
    const b = box.intersect(.{ .left = -(1 << 20), .top = -(1 << 20), .right = 1 << 20, .bottom = 1 << 20 });
    try raster.fill(&f, p.winding, false, .{ .x0 = b.left, .y0 = b.top, .x1 = b.right, .y1 = b.bottom }, Collect{ .out = out }, collect);
}

// out = out (mode) px
pub fn apply(out: *Pixels, mode: i32, px: *const Pixels, box: Rect) !void {
    switch (mode) {
        replace => try out.copyFrom(px),
        union_ => try out.addRegion(px),
        intersect => {
            var r = Pixels.init(a);
            defer r.deinit();
            for (px.items()) |q| {
                var t = Pixels.init(a);
                defer t.deinit();
                try t.copyFrom(out);
                t.intersect(q);
                try r.addRegion(&t);
            }
            try out.copyFrom(&r);
        },
        exclude => for (px.items()) |q| try out.subtract(q),
        complement => {
            var r = Pixels.init(a);
            defer r.deinit();
            try r.copyFrom(px);
            for (out.items()) |q| try r.subtract(q);
            try out.copyFrom(&r);
        },
        xor => {
            var x = Pixels.init(a);
            defer x.deinit();
            try x.copyFrom(px);
            for (out.items()) |q| try x.subtract(q);
            for (px.items()) |q| try out.subtract(q);
            try out.addRegion(&x);
        },
        else => {},
    }
    _ = box;
}
