// Walking the contours of an outline as lines and curves
const t = @import("types.zig");

pub const Error = error{InvalidOutline};

fn mid(a: t.Vector, b: t.Vector) t.Vector {
    return .{ .x = @divTrunc(a.x + b.x, 2), .y = @divTrunc(a.y + b.y, 2) };
}

const on = 1;
const conic = 0;

// ctx: move(p), line(p), conic(c, p), cubic(c1, c2, p), each !void
pub fn walk(o: *const t.Outline, ctx: anytype) !void {
    if (o.n_contours == 0) return;
    const pts = o.points orelse return error.InvalidOutline;
    const tags = o.tags orelse return error.InvalidOutline;
    const ends = o.contours orelse return error.InvalidOutline;
    var first: usize = 0;
    for (0..o.n_contours) |ci| {
        const last: usize = ends[ci];
        if (last < first or last >= o.n_points) return error.InvalidOutline;
        defer first = last + 1;
        var start = pts[first];
        var limit = last;
        const tag0 = tags[first] & 3;
        if (tag0 != on and tag0 != conic) return error.InvalidOutline;
        if (tag0 == conic) {
            if (tags[last] & 3 == on) {
                start = pts[last];
                limit = last - 1;
            } else start = mid(start, pts[last]);
        }
        try ctx.move(start);
        var j: usize = if (tag0 == conic) first else first + 1;
        var closed = false;
        while (j <= limit) {
            const tg = tags[j] & 3;
            if (tg == on) {
                try ctx.line(pts[j]);
                j += 1;
            } else if (tg == conic) {
                var c = pts[j];
                j += 1;
                while (true) {
                    if (j > limit) {
                        try ctx.conic(c, start);
                        closed = true;
                        break;
                    }
                    const p = pts[j];
                    const tg2 = tags[j] & 3;
                    if (tg2 == on) {
                        try ctx.conic(c, p);
                        j += 1;
                        break;
                    }
                    if (tg2 != conic) return error.InvalidOutline;
                    try ctx.conic(c, mid(c, p));
                    c = p;
                    j += 1;
                }
                if (closed) break;
            } else {
                if (j + 1 > limit) return error.InvalidOutline;
                const tg2 = tags[j + 1] & 3;
                if (tg2 == on or tg2 == conic) return error.InvalidOutline;
                const c1 = pts[j];
                const c2 = pts[j + 1];
                j += 2;
                if (j <= limit) {
                    try ctx.cubic(c1, c2, pts[j]);
                    j += 1;
                } else {
                    try ctx.cubic(c1, c2, start);
                    closed = true;
                    break;
                }
            }
        }
        if (!closed) try ctx.line(start);
    }
}

pub fn cbox(o: *const t.Outline) t.BBox {
    if (o.n_points == 0) return .{};
    const pts = o.points orelse return .{};
    var b: t.BBox = .{ .xMin = pts[0].x, .yMin = pts[0].y, .xMax = pts[0].x, .yMax = pts[0].y };
    for (pts[1..o.n_points]) |p| {
        b.xMin = @min(b.xMin, p.x);
        b.yMin = @min(b.yMin, p.y);
        b.xMax = @max(b.xMax, p.x);
        b.yMax = @max(b.yMax, p.y);
    }
    return b;
}
