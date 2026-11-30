// PATHS: between BeginPath and EndPath the drawing calls record
// figures in logical units instead of drawing (text adds nothing).
// The closed path is filled by the fill mode, stroked, made a region
// or the clip, read back, flattened or widened (each segment a box,
// each corner a square: no mitred joins). Polygon regions come from
// the same span filler.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../gdi.zig");
const shapes = @import("shapes.zig");
const state = @import("state.zig");
const regions = @import("regions.zig");
const gdi = zdos.gdi;
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const HDC = w.HDC;
const HGDIOBJ = w.HGDIOBJ;
const BOOL = w.BOOL;
const Rect = gdi.Rect;

pub const PT_CLOSEFIGURE: u8 = 1;
pub const PT_LINETO: u8 = 2;
pub const PT_BEZIERTO: u8 = 4;
pub const PT_MOVETO: u8 = 6;
const ALTERNATE = 1;

pub const Pt = struct { x: f32, y: f32, t: u8 };

pub const Path = struct {
    state: enum { none, open, closed } = .none,
    pts: std.ArrayListUnmanaged(Pt) = .empty,
    // the next segment starts a figure (at the current position)
    fresh: bool = true,

    pub fn clear(p: *Path) void {
        p.pts.clearRetainingCapacity();
        p.fresh = true;
    }

    pub fn deinit(p: *Path) void {
        p.pts.deinit(a);
    }
};

pub fn recording(dc: *const core.Dc) bool {
    return dc.path.state == .open;
}

fn put(dc: *core.Dc, x: f32, y: f32, t: u8) void {
    dc.path.pts.append(a, .{ .x = x, .y = y, .t = t }) catch {};
}

// A segment from the current position: a new figure there unless
// the last one ends at it
fn startHere(dc: *core.Dc) void {
    const x: f32 = @floatFromInt(dc.x);
    const y: f32 = @floatFromInt(dc.y);
    const p = dc.path.pts.items;
    if (!dc.path.fresh and p.len > 0 and @round(p[p.len - 1].x) == x and @round(p[p.len - 1].y) == y) return;
    put(dc, x, y, PT_MOVETO);
    dc.path.fresh = false;
}

// RECORDING (logical units; the callers keep the current position)

pub fn moveTo(dc: *core.Dc, x: i32, y: i32) void {
    const p = &dc.path.pts.items;
    // a move after a move replaces it:
    if (p.len > 0 and p.*[p.len - 1].t == PT_MOVETO) {
        p.*[p.len - 1] = .{ .x = @floatFromInt(x), .y = @floatFromInt(y), .t = PT_MOVETO };
    } else put(dc, @floatFromInt(x), @floatFromInt(y), PT_MOVETO);
    dc.path.fresh = false;
}

// These two move the current position to their end
pub fn lineTo(dc: *core.Dc, x: f32, y: f32) void {
    startHere(dc);
    put(dc, x, y, PT_LINETO);
    dc.x = @intFromFloat(@round(x));
    dc.y = @intFromFloat(@round(y));
}

pub fn bezierTo(dc: *core.Dc, p1: w.POINT, p2: w.POINT, p3: w.POINT) void {
    startHere(dc);
    for ([_]w.POINT{ p1, p2, p3 }) |q| put(dc, @floatFromInt(q.x), @floatFromInt(q.y), PT_BEZIERTO);
    dc.x = p3.x;
    dc.y = p3.y;
}

pub fn closeFigure(dc: *core.Dc) void {
    const p = dc.path.pts.items;
    if (p.len == 0 or dc.path.fresh) return;
    p[p.len - 1].t |= PT_CLOSEFIGURE;
    dc.path.fresh = true;
}

// A whole figure (logical points as floats); closed or open
pub fn figure(dc: *core.Dc, pts: []const [2]f32, closed: bool) void {
    if (pts.len == 0) return;
    put(dc, pts[0][0], pts[0][1], PT_MOVETO);
    for (pts[1..]) |q| put(dc, q[0], q[1], PT_LINETO);
    dc.path.fresh = false;
    if (closed) closeFigure(dc);
}

pub fn figureInts(dc: *core.Dc, pts: []const w.POINT, closed: bool) void {
    var buf: [1024][2]f32 = undefined;
    const n = @min(pts.len, buf.len);
    for (pts[0..n], 0..) |q, i| buf[i] = .{ @floatFromInt(q.x), @floatFromInt(q.y) };
    figure(dc, buf[0..n], closed);
}

// Picture points of an arc (shapes.zig's) back to logical units
pub fn figurePicture(dc: *core.Dc, pts: []const [2]f32, closed: bool) void {
    var buf: [1025][2]f32 = undefined;
    const n = @min(pts.len, buf.len);
    for (pts[0..n], 0..) |q, i| buf[i] = .{ q[0] - @as(f32, @floatFromInt(dc.ox)), q[1] - @as(f32, @floatFromInt(dc.oy)) };
    figure(dc, buf[0..n], closed);
}

// An ellipse in the box, as a closed figure
pub fn ellipse(dc: *core.Dc, l: i32, t: i32, r: i32, b: i32) void {
    var buf: [64][2]f32 = undefined;
    const cx = @as(f32, @floatFromInt(l + r)) / 2;
    const cy = @as(f32, @floatFromInt(t + b)) / 2;
    const rx = @as(f32, @floatFromInt(@abs(r - l))) / 2;
    const ry = @as(f32, @floatFromInt(@abs(b - t))) / 2;
    for (&buf, 0..) |*q, i| {
        const ang = 2 * std.math.pi * @as(f32, @floatFromInt(i)) / buf.len;
        q.* = .{ cx + rx * @cos(ang), cy - ry * @sin(ang) };
    }
    figure(dc, &buf, true);
}

// FIGURES OUT OF THE PATH: Béziers as line pieces, picture units

const Figure = struct { pts: [][2]f32, closed: bool };

const Flat = struct {
    figs: std.ArrayListUnmanaged(Figure) = .empty,
    store: std.ArrayListUnmanaged([2]f32) = .empty,
    ends: std.ArrayListUnmanaged(usize) = .empty,
    closed: std.ArrayListUnmanaged(bool) = .empty,

    fn deinit(f: *Flat) void {
        f.figs.deinit(a);
        f.store.deinit(a);
        f.ends.deinit(a);
        f.closed.deinit(a);
    }

    // The figures' slices, once the store is complete
    fn finish(f: *Flat) void {
        var at: usize = 0;
        for (f.ends.items, f.closed.items) |e, c| {
            if (e > at) f.figs.append(a, .{ .pts = f.store.items[at..e], .closed = c }) catch return;
            at = e;
        }
    }
};

fn bezierPoint(p0: [2]f32, p1: [2]f32, p2: [2]f32, p3: [2]f32, t: f32) [2]f32 {
    const u = 1 - t;
    return .{
        u * u * u * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t * t * t * p3[0],
        u * u * u * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t * t * t * p3[1],
    };
}

// offset: added to every point (logical to picture: the DC's origin)
fn flatten(pts: []const Pt, ox: f32, oy: f32) Flat {
    var f: Flat = .{};
    var i: usize = 0;
    var open = false;
    while (i < pts.len) {
        const q = pts[i];
        const kind = q.t & ~PT_CLOSEFIGURE;
        if (kind == PT_MOVETO) {
            if (open) {
                f.ends.append(a, f.store.items.len) catch {};
                f.closed.append(a, false) catch {};
            }
            f.store.append(a, .{ q.x + ox, q.y + oy }) catch {};
            open = true;
            i += 1;
        } else if (kind == PT_BEZIERTO and i + 2 < pts.len and f.store.items.len > 0) {
            const p0 = f.store.items[f.store.items.len - 1];
            const p1 = [2]f32{ pts[i].x + ox, pts[i].y + oy };
            const p2 = [2]f32{ pts[i + 1].x + ox, pts[i + 1].y + oy };
            const p3 = [2]f32{ pts[i + 2].x + ox, pts[i + 2].y + oy };
            for (1..17) |s| f.store.append(a, bezierPoint(p0, p1, p2, p3, @as(f32, @floatFromInt(s)) / 16)) catch {};
            i += 2;
            if (pts[i].t & PT_CLOSEFIGURE != 0) {
                f.ends.append(a, f.store.items.len) catch {};
                f.closed.append(a, true) catch {};
                open = false;
            }
            i += 1;
            continue;
        } else {
            f.store.append(a, .{ q.x + ox, q.y + oy }) catch {};
            i += 1;
        }
        if (q.t & PT_CLOSEFIGURE != 0 and open) {
            f.ends.append(a, f.store.items.len) catch {};
            f.closed.append(a, true) catch {};
            open = false;
        }
    }
    if (open) {
        f.ends.append(a, f.store.items.len) catch {};
        f.closed.append(a, false) catch {};
    }
    f.finish();
    return f;
}

fn flatOf(dc: *const core.Dc) Flat {
    return flatten(dc.path.pts.items, @floatFromInt(dc.ox), @floatFromInt(dc.oy));
}

// SPANS: each row's crossings of all figures' edges (each figure
// closed for this), the spans inside by the fill rule; emit(ctx, y,
// x0, x1) for each

pub fn spans(figs: []const []const [2]f32, wind: bool, ctx: anytype, comptime emit: fn (@TypeOf(ctx), i32, i32, i32) void) void {
    var lo: f32 = std.math.floatMax(f32);
    var hi: f32 = -std.math.floatMax(f32);
    for (figs) |pts| for (pts) |p| {
        lo = @min(lo, p[1]);
        hi = @max(hi, p[1]);
    };
    if (lo > hi) return;
    const Cross = struct { x: f32, dir: i32 };
    var xs: std.ArrayListUnmanaged(Cross) = .empty;
    defer xs.deinit(a);
    var y: i32 = @intFromFloat(@floor(lo));
    const end: i32 = @intFromFloat(@ceil(hi));
    while (y < end) : (y += 1) {
        const sy = @as(f32, @floatFromInt(y)) + 0.5;
        xs.clearRetainingCapacity();
        for (figs) |pts| {
            if (pts.len < 3) continue;
            for (pts, 0..) |p, i| {
                const q = pts[(i + 1) % pts.len];
                if ((p[1] <= sy) == (q[1] <= sy)) continue;
                xs.append(a, .{ .x = p[0] + (sy - p[1]) * (q[0] - p[0]) / (q[1] - p[1]), .dir = if (q[1] > p[1]) 1 else -1 }) catch return;
            }
        }
        std.mem.sort(Cross, xs.items, {}, struct {
            fn less(_: void, l: Cross, r: Cross) bool {
                return l.x < r.x;
            }
        }.less);
        var count: i32 = 0;
        var start: f32 = 0;
        for (xs.items) |cr| {
            const was_in = if (wind) count != 0 else @mod(count, 2) != 0;
            count += if (wind) cr.dir else 1;
            const now_in = if (wind) count != 0 else @mod(count, 2) != 0;
            if (!was_in and now_in) start = cr.x;
            if (was_in and !now_in) {
                const x0: i32 = @intFromFloat(@round(start));
                const x1: i32 = @intFromFloat(@round(cr.x));
                if (x1 > x0) emit(ctx, y, x0, x1);
            }
        }
    }
}

fn winding() bool {
    return state.polyFillMode() != ALTERNATE;
}

const Painter = struct { canvas: *gdi.Canvas, color: u32 };

fn paintSpan(p: *Painter, y: i32, x0: i32, x1: i32) void {
    p.canvas.fill(Rect.xywh(x0, y, x1 - x0, 1), p.color);
}

fn slices(f: *const Flat, out: *std.ArrayListUnmanaged([]const [2]f32)) void {
    for (f.figs.items) |fig| out.append(a, fig.pts) catch {};
}

fn fillFlat(dc: *core.Dc, f: *const Flat) void {
    const col = core.brushColor(dc, dc.brush) orelse return;
    var figs: std.ArrayListUnmanaged([]const [2]f32) = .empty;
    defer figs.deinit(a);
    slices(f, &figs);
    var c = dc.canvas();
    var p: Painter = .{ .canvas = &c, .color = col };
    spans(figs.items, winding(), &p, paintSpan);
}

fn strokeFlat(dc: *core.Dc, f: *const Flat) void {
    for (f.figs.items) |fig| shapes.outline(dc, fig.pts, fig.closed);
}

// A REGION from figures: rows with the same spans make one band

const Banding = struct {
    rgn: *gdi.Region,
    dx: i32,
    dy: i32,
    row_y: i32 = std.math.minInt(i32),
    row: std.ArrayListUnmanaged([2]i32) = .empty,
    band_y: i32 = 0,
    band_rows: i32 = 0,
    band: std.ArrayListUnmanaged([2]i32) = .empty,

    fn flushBand(b: *Banding) void {
        for (b.band.items) |s| b.rgn.add(.{
            .left = s[0] + b.dx,
            .top = b.band_y + b.dy,
            .right = s[1] + b.dx,
            .bottom = b.band_y + b.band_rows + b.dy,
        }) catch {};
        b.band.clearRetainingCapacity();
    }

    // the finished row: the band goes on if it's the same
    fn endRow(b: *Banding) void {
        if (b.row_y == std.math.minInt(i32)) return;
        const next = b.row_y == b.band_y + b.band_rows;
        const same = next and b.band.items.len == b.row.items.len and
            for (b.band.items, b.row.items) |p, q| {
                if (p[0] != q[0] or p[1] != q[1]) break false;
            } else true;
        if (same) {
            b.band_rows += 1;
        } else {
            b.flushBand();
            b.band.appendSlice(a, b.row.items) catch {};
            b.band_y = b.row_y;
            b.band_rows = 1;
        }
        b.row.clearRetainingCapacity();
    }
};

fn bandSpan(b: *Banding, y: i32, x0: i32, x1: i32) void {
    if (y != b.row_y) {
        b.endRow();
        b.row_y = y;
    }
    b.row.append(a, .{ x0, x1 }) catch {};
}

// The figures' area into rgn, moved by dx, dy
pub fn regionOfFigures(figs: []const []const [2]f32, wind: bool, rgn: *gdi.Region, dx: i32, dy: i32) void {
    var b: Banding = .{ .rgn = rgn, .dx = dx, .dy = dy };
    defer {
        b.row.deinit(a);
        b.band.deinit(a);
    }
    spans(figs, wind, &b, bandSpan);
    b.endRow();
    b.flushBand();
}

fn newRegion() ?struct { h: HGDIOBJ, g: *gdi.Region } {
    const h = regions.CreateRectRgn(0, 0, 0, 0);
    const g = regions.regionOf(h) orelse return null;
    return .{ .h = h, .g = g };
}

// The path's area as a region in the DC's own units (picture less
// its base), the path given up
fn pathRegion(dc: *core.Dc) HGDIOBJ {
    var f = flatOf(dc);
    defer f.deinit();
    const r = newRegion() orelse return 0;
    var figs: std.ArrayListUnmanaged([]const [2]f32) = .empty;
    defer figs.deinit(a);
    slices(&f, &figs);
    regionOfFigures(figs.items, winding(), r.g, -dc.base_ox, -dc.base_oy);
    return r.h;
}

fn done(dc: *core.Dc) void {
    dc.path.clear();
    dc.path.state = .none;
}

fn closedPath(hdc: HDC) ?*core.Dc {
    const dc = core.dcOf(hdc) orelse return null;
    if (dc.path.state != .closed) return null;
    return dc;
}

// THE CALLS

pub fn BeginPath(hdc: HDC) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    dc.path.clear();
    dc.path.state = .open;
    return 1;
}

pub fn EndPath(hdc: HDC) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    if (dc.path.state != .open) return 0;
    dc.path.state = .closed;
    return 1;
}

pub fn AbortPath(hdc: HDC) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    done(dc);
    return 1;
}

pub fn CloseFigure(hdc: HDC) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    if (dc.path.state != .open) return 0;
    closeFigure(dc);
    return 1;
}

pub fn FillPath(hdc: HDC) callconv(cc) BOOL {
    const dc = closedPath(hdc) orelse return 0;
    var f = flatOf(dc);
    defer f.deinit();
    fillFlat(dc, &f);
    done(dc);
    return 1;
}

pub fn StrokePath(hdc: HDC) callconv(cc) BOOL {
    const dc = closedPath(hdc) orelse return 0;
    var f = flatOf(dc);
    defer f.deinit();
    strokeFlat(dc, &f);
    done(dc);
    return 1;
}

pub fn StrokeAndFillPath(hdc: HDC) callconv(cc) BOOL {
    const dc = closedPath(hdc) orelse return 0;
    var f = flatOf(dc);
    defer f.deinit();
    fillFlat(dc, &f);
    strokeFlat(dc, &f);
    done(dc);
    return 1;
}

pub fn FlattenPath(hdc: HDC) callconv(cc) BOOL {
    const dc = closedPath(hdc) orelse return 0;
    var f = flatten(dc.path.pts.items, 0, 0);
    defer f.deinit();
    dc.path.clear();
    for (f.figs.items) |fig| figure(dc, fig.pts, fig.closed);
    return 1;
}

// The pen's outline: a box along each segment and a square at
// each corner, which filled by winding make the stroke's area
pub fn WidenPath(hdc: HDC) callconv(cc) BOOL {
    const dc = closedPath(hdc) orelse return 0;
    const pen = core.penOf(dc) orelse return 0;
    const hw = @as(f32, @floatFromInt(@max(pen.width, 1))) / 2;
    var f = flatten(dc.path.pts.items, 0, 0);
    defer f.deinit();
    dc.path.clear();
    for (f.figs.items) |fig| {
        const segs = if (fig.closed) fig.pts.len else fig.pts.len -| 1;
        for (0..segs) |i| {
            const p = fig.pts[i];
            const q = fig.pts[(i + 1) % fig.pts.len];
            const dx = q[0] - p[0];
            const dy = q[1] - p[1];
            const len = @sqrt(dx * dx + dy * dy);
            if (len == 0) continue;
            const nx = -dy / len * hw;
            const ny = dx / len * hw;
            figure(dc, &.{ .{ p[0] + nx, p[1] + ny }, .{ q[0] + nx, q[1] + ny }, .{ q[0] - nx, q[1] - ny }, .{ p[0] - nx, p[1] - ny } }, true);
        }
        for (fig.pts) |p| figure(dc, &.{ .{ p[0] - hw, p[1] - hw }, .{ p[0] + hw, p[1] - hw }, .{ p[0] + hw, p[1] + hw }, .{ p[0] - hw, p[1] + hw } }, true);
    }
    return 1;
}

pub fn PathToRegion(hdc: HDC) callconv(cc) HGDIOBJ {
    const dc = closedPath(hdc) orelse return 0;
    const h = pathRegion(dc);
    done(dc);
    return h;
}

// The path's area combined with the clip by mode (RGN_AND ...)
pub fn SelectClipPath(hdc: HDC, mode: i32) callconv(cc) BOOL {
    const dc = closedPath(hdc) orelse return 0;
    const h = pathRegion(dc);
    if (h == 0) return 0;
    defer _ = core.deleteObject(h);
    done(dc);
    return @intFromBool(regions.ExtSelectClipRgn(hdc, h, mode) != 0);
}

// Its points (logical, rounded) and their types; n 0: how many
pub fn GetPath(hdc: HDC, out: ?[*]w.POINT, types: ?[*]u8, n: i32) callconv(cc) i32 {
    const dc = closedPath(hdc) orelse return -1;
    const p = dc.path.pts.items;
    if (n == 0) return @intCast(p.len);
    if (n < p.len) return -1;
    const o = out orelse return -1;
    const t = types orelse return -1;
    for (p, 0..) |q, i| {
        o[i] = .{ .x = @intFromFloat(@round(q.x)), .y = @intFromFloat(@round(q.y)) };
        t[i] = q.t;
    }
    return @intCast(p.len);
}

// Moves, lines and Béziers by their types, drawn or recorded
pub fn PolyDraw(hdc: HDC, pts: ?[*]const w.POINT, types: ?[*]const u8, n: i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const p = pts orelse return 0;
    const t = types orelse return 0;
    const count: usize = @intCast(@max(n, 0));
    var start = w.POINT{ .x = dc.x, .y = dc.y };
    var i: usize = 0;
    while (i < count) {
        const kind = t[i] & ~PT_CLOSEFIGURE;
        var last = i;
        switch (kind) {
            PT_MOVETO => {
                _ = core.MoveToEx(hdc, p[i].x, p[i].y, null);
                start = p[i];
            },
            PT_LINETO => _ = core.LineTo(hdc, p[i].x, p[i].y),
            PT_BEZIERTO => {
                if (i + 2 >= count) return 0;
                _ = shapes.PolyBezierTo(hdc, p + i, 3);
                last = i + 2;
            },
            else => return 0,
        }
        if (t[last] & PT_CLOSEFIGURE != 0) {
            if (recording(dc)) {
                closeFigure(dc);
            } else {
                _ = core.LineTo(hdc, start.x, start.y);
            }
        }
        i = last + 1;
    }
    return 1;
}

// A line from the current position to the arc's start, then the arc
// (degrees, counterclockwise from the x axis); the position its end
pub fn AngleArc(hdc: HDC, x: i32, y: i32, r: u32, start: f32, sweep: f32) callconv(cc) BOOL {
    _ = core.dcOf(hdc) orelse return 0;
    const steps: usize = @max(8, @min(255, @as(usize, @intFromFloat(@abs(sweep) / 4)) + 1));
    var buf: [256]w.POINT = undefined;
    const rf: f32 = @floatFromInt(r);
    for (0..steps + 1) |i| {
        const ang = (start + sweep * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(steps))) * std.math.pi / 180;
        buf[i] = .{ .x = x + @as(i32, @intFromFloat(@round(rf * @cos(ang)))), .y = y - @as(i32, @intFromFloat(@round(rf * @sin(ang)))) };
    }
    return shapes.PolylineTo(hdc, &buf, @intCast(steps + 1));
}

var miter: f32 = 10;

pub fn SetMiterLimit(hdc: HDC, limit: f32, old: ?*f32) callconv(cc) BOOL {
    _ = core.dcOf(hdc) orelse return 0;
    if (limit < 1) return 0;
    if (old) |o| o.* = miter;
    miter = limit;
    return 1;
}

pub fn GetMiterLimit(hdc: HDC, out: ?*f32) callconv(cc) BOOL {
    _ = core.dcOf(hdc) orelse return 0;
    (out orelse return 0).* = miter;
    return 1;
}

// POLYGON REGIONS (regions.zig's): the polygons' own area

pub fn polyRegion(pts: [*]const w.POINT, counts: []const i32, mode: i32, rgn: *gdi.Region) void {
    var store: std.ArrayListUnmanaged([2]f32) = .empty;
    defer store.deinit(a);
    var figs: std.ArrayListUnmanaged([]const [2]f32) = .empty;
    defer figs.deinit(a);
    var at: usize = 0;
    for (counts) |k| {
        const n: usize = @intCast(@max(k, 0));
        for (pts[at .. at + n]) |q| store.append(a, .{ @floatFromInt(q.x), @floatFromInt(q.y) }) catch return;
        at += n;
    }
    at = 0;
    for (counts) |k| {
        const n: usize = @intCast(@max(k, 0));
        figs.append(a, store.items[at .. at + n]) catch return;
        at += n;
    }
    regionOfFigures(figs.items, mode != ALTERNATE, rgn, 0, 0);
}
