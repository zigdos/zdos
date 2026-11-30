// Rectangles as Win32's RECT, and regions: lists of rectangles that
// don't overlap, for clipping and dirty areas.
const std = @import("std");

pub const Rect = extern struct {
    left: i32 = 0,
    top: i32 = 0,
    right: i32 = 0, // not included
    bottom: i32 = 0,

    pub fn xywh(x: i32, y: i32, w: i32, h: i32) Rect {
        return .{ .left = x, .top = y, .right = x + w, .bottom = y + h };
    }

    pub fn width(r: Rect) i32 {
        return r.right - r.left;
    }

    pub fn height(r: Rect) i32 {
        return r.bottom - r.top;
    }

    pub fn isEmpty(r: Rect) bool {
        return r.right <= r.left or r.bottom <= r.top;
    }

    pub fn intersect(a: Rect, b: Rect) Rect {
        return .{
            .left = @max(a.left, b.left),
            .top = @max(a.top, b.top),
            .right = @min(a.right, b.right),
            .bottom = @min(a.bottom, b.bottom),
        };
    }

    pub fn overlaps(a: Rect, b: Rect) bool {
        return !a.intersect(b).isEmpty();
    }

    // The smallest rectangle holding both; an empty one counts nothing
    pub fn hull(a: Rect, b: Rect) Rect {
        if (a.isEmpty()) return b;
        if (b.isEmpty()) return a;
        return .{
            .left = @min(a.left, b.left),
            .top = @min(a.top, b.top),
            .right = @max(a.right, b.right),
            .bottom = @max(a.bottom, b.bottom),
        };
    }

    pub fn contains(r: Rect, x: i32, y: i32) bool {
        return x >= r.left and x < r.right and y >= r.top and y < r.bottom;
    }

    pub fn offset(r: Rect, dx: i32, dy: i32) Rect {
        return .{ .left = r.left + dx, .top = r.top + dy, .right = r.right + dx, .bottom = r.bottom + dy };
    }

    // Grown by d on each side (negative: shrunk)
    pub fn inset(r: Rect, d: i32) Rect {
        return .{ .left = r.left + d, .top = r.top + d, .right = r.right - d, .bottom = r.bottom - d };
    }

    pub fn area(r: Rect) i64 {
        if (r.isEmpty()) return 0;
        return @as(i64, r.width()) * r.height();
    }
};

pub const Region = struct {
    rects: std.ArrayListUnmanaged(Rect) = .empty,
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) Region {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Region) void {
        self.rects.deinit(self.allocator);
    }

    pub fn clear(self: *Region) void {
        self.rects.clearRetainingCapacity();
    }

    pub fn isEmpty(self: *const Region) bool {
        return self.rects.items.len == 0;
    }

    pub fn items(self: *const Region) []const Rect {
        return self.rects.items;
    }

    pub fn set(self: *Region, r: Rect) !void {
        self.clear();
        if (!r.isEmpty()) try self.rects.append(self.allocator, r);
    }

    pub fn copyFrom(self: *Region, other: *const Region) !void {
        self.clear();
        try self.rects.appendSlice(self.allocator, other.rects.items);
    }

    pub fn bounds(self: *const Region) Rect {
        var b: Rect = .{};
        for (self.rects.items) |r| b = b.hull(r);
        return b;
    }

    pub fn contains(self: *const Region, x: i32, y: i32) bool {
        for (self.rects.items) |r| {
            if (r.contains(x, y)) return true;
        }
        return false;
    }

    pub fn area(self: *const Region) i64 {
        var n: i64 = 0;
        for (self.rects.items) |r| n += r.area();
        return n;
    }

    // r's parts not yet in it are added
    pub fn add(self: *Region, r: Rect) !void {
        if (r.isEmpty()) return;
        var pieces: std.ArrayListUnmanaged(Rect) = .empty;
        defer pieces.deinit(self.allocator);
        try pieces.append(self.allocator, r);
        for (self.rects.items) |have| {
            var i: usize = 0;
            while (i < pieces.items.len) {
                const p = pieces.items[i];
                if (!p.overlaps(have)) {
                    i += 1;
                    continue;
                }
                _ = pieces.swapRemove(i);
                var out: [4]Rect = undefined;
                for (cut(p, have, &out)) |q| try pieces.append(self.allocator, q);
            }
        }
        try self.rects.appendSlice(self.allocator, pieces.items);
        self.merge();
    }

    pub fn addRegion(self: *Region, other: *const Region) !void {
        for (other.rects.items) |r| try self.add(r);
    }

    pub fn subtract(self: *Region, r: Rect) !void {
        if (r.isEmpty()) return;
        var i: usize = 0;
        const n = self.rects.items.len;
        var kept: usize = 0;
        // the pieces go to the end; the rest moves down:
        while (i < n) : (i += 1) {
            const have = self.rects.items[i];
            if (!have.overlaps(r)) {
                self.rects.items[kept] = have;
                kept += 1;
                continue;
            }
            var out: [4]Rect = undefined;
            for (cut(have, r, &out)) |q| try self.rects.append(self.allocator, q);
        }
        const extra = self.rects.items.len - n;
        std.mem.copyForwards(Rect, self.rects.items[kept .. kept + extra], self.rects.items[n..]);
        self.rects.shrinkRetainingCapacity(kept + extra);
        self.merge();
    }

    pub fn intersect(self: *Region, r: Rect) void {
        var kept: usize = 0;
        for (self.rects.items) |have| {
            const c = have.intersect(r);
            if (c.isEmpty()) continue;
            self.rects.items[kept] = c;
            kept += 1;
        }
        self.rects.shrinkRetainingCapacity(kept);
    }

    pub fn offset(self: *Region, dx: i32, dy: i32) void {
        for (self.rects.items) |*r| r.* = r.offset(dx, dy);
    }

    // Neighbours of the same height side by side, or the same
    // width one above the other, become one
    fn merge(self: *Region) void {
        var changed = true;
        while (changed) {
            changed = false;
            var i: usize = 0;
            outer: while (i < self.rects.items.len) : (i += 1) {
                var j = i + 1;
                while (j < self.rects.items.len) : (j += 1) {
                    const a = self.rects.items[i];
                    const b = self.rects.items[j];
                    const side = a.top == b.top and a.bottom == b.bottom and (a.right == b.left or b.right == a.left);
                    const stacked = a.left == b.left and a.right == b.right and (a.bottom == b.top or b.bottom == a.top);
                    if (side or stacked) {
                        self.rects.items[i] = a.hull(b);
                        _ = self.rects.swapRemove(j);
                        changed = true;
                        continue :outer;
                    }
                }
            }
        }
    }
};

// a without b, in up to 4 rectangles (above, below, left, right)
pub fn cut(a: Rect, b: Rect, out: *[4]Rect) []Rect {
    const c = a.intersect(b);
    if (c.isEmpty()) {
        out[0] = a;
        return out[0..1];
    }
    var n: usize = 0;
    if (a.top < c.top) {
        out[n] = .{ .left = a.left, .top = a.top, .right = a.right, .bottom = c.top };
        n += 1;
    }
    if (c.bottom < a.bottom) {
        out[n] = .{ .left = a.left, .top = c.bottom, .right = a.right, .bottom = a.bottom };
        n += 1;
    }
    if (a.left < c.left) {
        out[n] = .{ .left = a.left, .top = c.top, .right = c.left, .bottom = c.bottom };
        n += 1;
    }
    if (c.right < a.right) {
        out[n] = .{ .left = c.right, .top = c.top, .right = a.right, .bottom = c.bottom };
        n += 1;
    }
    return out[0..n];
}
