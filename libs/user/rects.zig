// RECTANGLES as USER32 has them: right and bottom outside, empty
// when either side has no width
const w = @import("zdos").win32;
const cc = w.cc;
const BOOL = w.BOOL;
const RECT = w.RECT;

fn empty(r: RECT) bool {
    return r.right <= r.left or r.bottom <= r.top;
}

pub fn SetRect(r: ?*RECT, l: i32, t: i32, rt: i32, b: i32) callconv(cc) BOOL {
    (r orelse return 0).* = .{ .left = l, .top = t, .right = rt, .bottom = b };
    return 1;
}

pub fn SetRectEmpty(r: ?*RECT) callconv(cc) BOOL {
    (r orelse return 0).* = .{};
    return 1;
}

pub fn CopyRect(dst: ?*RECT, src: ?*const RECT) callconv(cc) BOOL {
    (dst orelse return 0).* = (src orelse return 0).*;
    return 1;
}

pub fn InflateRect(r: ?*RECT, dx: i32, dy: i32) callconv(cc) BOOL {
    const p = r orelse return 0;
    p.left -= dx;
    p.top -= dy;
    p.right += dx;
    p.bottom += dy;
    return 1;
}

pub fn OffsetRect(r: ?*RECT, dx: i32, dy: i32) callconv(cc) BOOL {
    const p = r orelse return 0;
    p.* = p.offset(dx, dy);
    return 1;
}

pub fn IsRectEmpty(r: ?*const RECT) callconv(cc) BOOL {
    return @intFromBool(empty((r orelse return 1).*));
}

pub fn EqualRect(x: ?*const RECT, y: ?*const RECT) callconv(cc) BOOL {
    const p = x orelse return 0;
    const q = y orelse return 0;
    return @intFromBool(p.left == q.left and p.top == q.top and p.right == q.right and p.bottom == q.bottom);
}

pub fn PtInRect(r: ?*const RECT, pt: w.POINT) callconv(cc) BOOL {
    const p = r orelse return 0;
    return @intFromBool(pt.x >= p.left and pt.x < p.right and pt.y >= p.top and pt.y < p.bottom);
}

// Empty results are 0, 0, 0, 0 (and FALSE), as Windows
pub fn IntersectRect(out: ?*RECT, x: ?*const RECT, y: ?*const RECT) callconv(cc) BOOL {
    const o = out orelse return 0;
    const p = (x orelse return 0).*;
    const q = (y orelse return 0).*;
    const r: RECT = .{ .left = @max(p.left, q.left), .top = @max(p.top, q.top), .right = @min(p.right, q.right), .bottom = @min(p.bottom, q.bottom) };
    if (empty(r)) {
        o.* = .{};
        return 0;
    }
    o.* = r;
    return 1;
}

// An empty one doesn't count
pub fn UnionRect(out: ?*RECT, x: ?*const RECT, y: ?*const RECT) callconv(cc) BOOL {
    const o = out orelse return 0;
    const p = (x orelse return 0).*;
    const q = (y orelse return 0).*;
    if (empty(p) and empty(q)) {
        o.* = .{};
        return 0;
    }
    if (empty(p)) {
        o.* = q;
        return 1;
    }
    if (empty(q)) {
        o.* = p;
        return 1;
    }
    o.* = .{ .left = @min(p.left, q.left), .top = @min(p.top, q.top), .right = @max(p.right, q.right), .bottom = @max(p.bottom, q.bottom) };
    return 1;
}

// x less y where y covers a whole side of it; else x
pub fn SubtractRect(out: ?*RECT, x: ?*const RECT, y: ?*const RECT) callconv(cc) BOOL {
    const o = out orelse return 0;
    var r = (x orelse return 0).*;
    const q = (y orelse return 0).*;
    if (q.top <= r.top and q.bottom >= r.bottom) {
        if (q.left <= r.left and q.right > r.left) r.left = @min(q.right, r.right);
        if (q.right >= r.right and q.left < r.right) r.right = @max(q.left, r.left);
    }
    if (q.left <= r.left and q.right >= r.right) {
        if (q.top <= r.top and q.bottom > r.top) r.top = @min(q.bottom, r.bottom);
        if (q.bottom >= r.bottom and q.top < r.bottom) r.bottom = @max(q.top, r.top);
    }
    if (empty(r)) {
        o.* = .{};
        return 0;
    }
    o.* = r;
    return 1;
}
