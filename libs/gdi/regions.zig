// REGIONS AND CLIPPING: a region is rectangles (device units: a DC's
// own origin, not its viewport's); a DC draws within the window's (or
// bitmap's) area cut by the region selected and the clip rectangles.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../gdi.zig");
const paths = @import("paths.zig");
const gdi = zdos.gdi;
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const HDC = w.HDC;
const HGDIOBJ = w.HGDIOBJ;
const BOOL = w.BOOL;
const Rect = gdi.Rect;

const ERROR = 0;
const NULLREGION = 1;
const SIMPLEREGION = 2;
const COMPLEXREGION = 3;

const RGN_AND = 1;
const RGN_OR = 2;
const RGN_XOR = 3;
const RGN_DIFF = 4;
const RGN_COPY = 5;

pub fn regionOf(h: HGDIOBJ) ?*gdi.Region {
    const o = core.get(h, .region) orelse return null;
    return o.rgn;
}

fn kind(g: *const gdi.Region) i32 {
    const n = g.items().len;
    return if (n == 0) NULLREGION else if (n == 1) SIMPLEREGION else COMPLEXREGION;
}

fn make(r: Rect) HGDIOBJ {
    const g = a.create(gdi.Region) catch return 0;
    g.* = gdi.Region.init(a);
    if (!r.isEmpty()) g.set(r) catch {};
    const h = core.new(.{ .kind = .region, .rgn = g });
    if (h == 0) {
        g.deinit();
        a.destroy(g);
    }
    return h;
}

fn ordered(l: i32, t: i32, r: i32, b: i32) Rect {
    return .{ .left = @min(l, r), .top = @min(t, b), .right = @max(l, r), .bottom = @max(t, b) };
}

pub fn CreateRectRgn(l: i32, t: i32, r: i32, b: i32) callconv(cc) HGDIOBJ {
    return make(ordered(l, t, r, b));
}

pub fn CreateRectRgnIndirect(r: ?*const w.RECT) callconv(cc) HGDIOBJ {
    const p = r orelse return 0;
    return make(ordered(p.left, p.top, p.right, p.bottom));
}

// Corners rounded by quarter ellipses ew x eh (an ellipse when they
// meet): a rectangle a row, its span at the row's middle
fn rounded(box: Rect, ew: i32, eh: i32) HGDIOBJ {
    const h = make(.{});
    const g = regionOf(h) orelse return 0;
    const rx = @as(f32, @floatFromInt(std.math.clamp(ew, 0, box.width()))) / 2;
    const ry = @as(f32, @floatFromInt(std.math.clamp(eh, 0, box.height()))) / 2;
    const height: f32 = @floatFromInt(box.height());
    var y = box.top;
    while (y < box.bottom) : (y += 1) {
        const fy = @as(f32, @floatFromInt(y - box.top)) + 0.5;
        const edge = @min(fy, height - fy); // to the nearer of top and bottom
        var inset: f32 = 0;
        if (ry > 0 and edge < ry) {
            const d = (ry - edge) / ry;
            inset = rx * (1 - @sqrt(1 - d * d));
        }
        const in: i32 = @intFromFloat(@round(inset));
        if (box.right - in > box.left + in) g.add(.{ .left = box.left + in, .top = y, .right = box.right - in, .bottom = y + 1 }) catch {};
    }
    return h;
}

pub fn CreateRoundRectRgn(l: i32, t: i32, r: i32, b: i32, ew: i32, eh: i32) callconv(cc) HGDIOBJ {
    return rounded(ordered(l, t, r, b), ew, eh);
}

pub fn CreateEllipticRgn(l: i32, t: i32, r: i32, b: i32) callconv(cc) HGDIOBJ {
    const box = ordered(l, t, r, b);
    return rounded(box, box.width(), box.height());
}

pub fn CreateEllipticRgnIndirect(r: ?*const w.RECT) callconv(cc) HGDIOBJ {
    const p = r orelse return 0;
    return CreateEllipticRgn(p.left, p.top, p.right, p.bottom);
}

pub fn CreatePolygonRgn(pts: ?[*]const w.POINT, n: i32, mode: i32) callconv(cc) HGDIOBJ {
    const p = pts orelse return 0;
    if (n <= 0) return make(.{});
    return polygons(p, &.{n}, mode);
}

// The polygons' area by the fill mode (paths.zig's spans)
pub fn polygons(pts: [*]const w.POINT, counts: []const i32, mode: i32) HGDIOBJ {
    const h = make(.{});
    const g = regionOf(h) orelse return 0;
    paths.polyRegion(pts, counts, mode, g);
    return h;
}

pub fn SetRectRgn(h: HGDIOBJ, l: i32, t: i32, r: i32, b: i32) callconv(cc) BOOL {
    const g = regionOf(h) orelse return 0;
    g.clear();
    const box = ordered(l, t, r, b);
    if (!box.isEmpty()) g.set(box) catch return 0;
    return 1;
}

// dst from x and y; x - y and the symmetric difference by rectangles
pub fn CombineRgn(dst_h: HGDIOBJ, x_h: HGDIOBJ, y_h: HGDIOBJ, mode: i32) callconv(cc) i32 {
    const dst = regionOf(dst_h) orelse return ERROR;
    const x = regionOf(x_h) orelse return ERROR;
    var out = gdi.Region.init(a);
    defer out.deinit();
    switch (mode) {
        RGN_COPY => out.copyFrom(x) catch return ERROR,
        RGN_AND, RGN_OR, RGN_DIFF, RGN_XOR => {
            const y = regionOf(y_h) orelse return ERROR;
            switch (mode) {
                RGN_AND => for (x.items()) |rx| for (y.items()) |ry| {
                    const i = rx.intersect(ry);
                    if (!i.isEmpty()) out.add(i) catch return ERROR;
                },
                RGN_OR => {
                    out.copyFrom(x) catch return ERROR;
                    out.addRegion(y) catch return ERROR;
                },
                RGN_DIFF => {
                    out.copyFrom(x) catch return ERROR;
                    for (y.items()) |ry| out.subtract(ry) catch return ERROR;
                },
                else => {
                    out.copyFrom(x) catch return ERROR;
                    for (y.items()) |ry| out.subtract(ry) catch return ERROR;
                    var rest = gdi.Region.init(a);
                    defer rest.deinit();
                    rest.copyFrom(y) catch return ERROR;
                    for (x.items()) |rx| rest.subtract(rx) catch return ERROR;
                    out.addRegion(&rest) catch return ERROR;
                },
            }
        },
        else => return ERROR,
    }
    dst.copyFrom(&out) catch return ERROR;
    return kind(dst);
}

pub fn OffsetRgn(h: HGDIOBJ, dx: i32, dy: i32) callconv(cc) i32 {
    const g = regionOf(h) orelse return ERROR;
    g.offset(dx, dy);
    return kind(g);
}

pub fn GetRgnBox(h: HGDIOBJ, out: ?*w.RECT) callconv(cc) i32 {
    const g = regionOf(h) orelse return ERROR;
    const o = out orelse return ERROR;
    o.* = if (g.isEmpty()) .{} else g.bounds();
    return kind(g);
}

pub fn PtInRegion(h: HGDIOBJ, x: i32, y: i32) callconv(cc) BOOL {
    const g = regionOf(h) orelse return 0;
    return @intFromBool(g.contains(x, y));
}

pub fn RectInRegion(h: HGDIOBJ, r: ?*const w.RECT) callconv(cc) BOOL {
    const g = regionOf(h) orelse return 0;
    const p = (r orelse return 0).*;
    for (g.items()) |q| if (!q.intersect(p).isEmpty()) return 1;
    return 0;
}

pub fn EqualRgn(x_h: HGDIOBJ, y_h: HGDIOBJ) callconv(cc) BOOL {
    const x = regionOf(x_h) orelse return 0;
    const y = regionOf(y_h) orelse return 0;
    if (x.area() != y.area()) return 0;
    var d = gdi.Region.init(a);
    defer d.deinit();
    d.copyFrom(x) catch return 0;
    for (y.items()) |r| d.subtract(r) catch return 0;
    return @intFromBool(d.isEmpty());
}

const XFORM = extern struct { m11: f32, m12: f32, m21: f32, m22: f32, dx: f32, dy: f32 };

// A region of RGNDATA's rectangles; a transform only scaled and
// moved (rotations and shears: refused)
pub fn ExtCreateRegion(xf: ?*const anyopaque, count: u32, data: ?*const anyopaque) callconv(cc) HGDIOBJ {
    const d: [*]const u8 = @ptrCast(data orelse return 0);
    if (count < 32) return 0;
    const head = std.mem.readInt(u32, d[0..4], .little);
    const n = std.mem.readInt(u32, d[8..12], .little);
    if (head < 32 or head + @as(u64, n) * 16 > count) return 0;
    var t = XFORM{ .m11 = 1, .m12 = 0, .m21 = 0, .m22 = 1, .dx = 0, .dy = 0 };
    if (xf) |p| t = @as(*align(1) const XFORM, @ptrCast(p)).*;
    if (t.m12 != 0 or t.m21 != 0) return 0;
    const h = make(.{});
    const g = regionOf(h) orelse return 0;
    for (0..n) |i| {
        var v: [4]i32 = undefined;
        for (&v, 0..) |*x, k| x.* = std.mem.readInt(i32, d[head + i * 16 + k * 4 ..][0..4], .little);
        const sx = struct {
            fn f(c: i32, m: f32, o: f32) i32 {
                return @intFromFloat(@round(@as(f32, @floatFromInt(c)) * m + o));
            }
        }.f;
        const r = ordered(sx(v[0], t.m11, t.dx), sx(v[1], t.m22, t.dy), sx(v[2], t.m11, t.dx), sx(v[3], t.m22, t.dy));
        if (!r.isEmpty()) g.add(r) catch {
            _ = core.deleteObject(h);
            return 0;
        };
    }
    return h;
}

// Its rectangles as RGNDATA (a 32-byte header, then RECTs)
pub fn GetRegionData(h: HGDIOBJ, size: u32, out: ?[*]u8) callconv(cc) u32 {
    const g = regionOf(h) orelse return 0;
    const rects = g.items();
    const need: u32 = @intCast(32 + rects.len * 16);
    const o = out orelse return need;
    if (size < need) return 0;
    @memset(o[0..32], 0);
    std.mem.writeInt(u32, o[0..4], 32, .little);
    std.mem.writeInt(u32, o[4..8], 1, .little); // RDH_RECTANGLES
    std.mem.writeInt(u32, o[8..12], @intCast(rects.len), .little);
    std.mem.writeInt(u32, o[12..16], @intCast(rects.len * 16), .little);
    const b = if (g.isEmpty()) Rect{} else g.bounds();
    for ([_]i32{ b.left, b.top, b.right, b.bottom }, 0..) |v, i| std.mem.writeInt(i32, o[16 + i * 4 ..][0..4], v, .little);
    for (rects, 0..) |r, i| for ([_]i32{ r.left, r.top, r.right, r.bottom }, 0..) |v, k| {
        std.mem.writeInt(i32, o[32 + i * 16 + k * 4 ..][0..4], v, .little);
    };
    return need;
}

// FILLING REGIONS (in the DC's device units: its viewport not counted)

fn regionFill(hdc: HDC, h: HGDIOBJ, brush: HGDIOBJ, frame: ?[2]i32) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const g = regionOf(h) orelse return 0;
    const col = core.brushColor(dc, brush) orelse return 1;
    var c = dc.canvas();
    for (g.items()) |r| {
        const at = r.offset(dc.base_ox, dc.base_oy);
        if (frame) |f| {
            c.fill(Rect.xywh(at.left, at.top, at.width(), f[1]), col);
            c.fill(Rect.xywh(at.left, at.bottom - f[1], at.width(), f[1]), col);
            c.fill(Rect.xywh(at.left, at.top, f[0], at.height()), col);
            c.fill(Rect.xywh(at.right - f[0], at.top, f[0], at.height()), col);
        } else c.fill(at, col);
    }
    return 1;
}

pub fn FillRgn(hdc: HDC, h: HGDIOBJ, brush: HGDIOBJ) callconv(cc) BOOL {
    return regionFill(hdc, h, brush, null);
}

pub fn PaintRgn(hdc: HDC, h: HGDIOBJ) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    return regionFill(hdc, h, dc.brush, null);
}

pub fn FrameRgn(hdc: HDC, h: HGDIOBJ, brush: HGDIOBJ, fw: i32, fh: i32) callconv(cc) BOOL {
    return regionFill(hdc, h, brush, .{ @max(fw, 1), @max(fh, 1) });
}

pub fn InvertRgn(hdc: HDC, h: HGDIOBJ) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const g = regionOf(h) orelse return 0;
    for (g.items()) |r| core.blit(dc, r.left - dc.vp_x + dc.wo_x, r.top - dc.vp_y + dc.wo_y, r.width(), r.height(), null, 0, 0, 0, 0, r.width(), r.height(), 0x00550009);
    return 1;
}

// THE CLIP: the window's area, cut by the region and rectangles

const RGN_DEFAULT = RGN_COPY;

// The clip from the base, cut by g (device units) as mode says
pub fn ExtSelectClipRgn(hdc: HDC, h: HGDIOBJ, mode: i32) callconv(cc) i32 {
    const dc = core.dcOf(hdc) orelse return ERROR;
    const base = &(dc.base_clip orelse return ERROR);
    if (h == 0) {
        if (mode != RGN_COPY) return ERROR;
        dc.clip.copyFrom(base) catch return ERROR;
        return kind(&dc.clip);
    }
    const g = regionOf(h) orelse return ERROR;
    // the region where it lands in the picture, cut to the base:
    var at = gdi.Region.init(a);
    defer at.deinit();
    for (g.items()) |r| for (base.items()) |b| {
        const i = r.offset(dc.base_ox, dc.base_oy).intersect(b);
        if (!i.isEmpty()) at.add(i) catch return ERROR;
    };
    switch (mode) {
        RGN_COPY => dc.clip.copyFrom(&at) catch return ERROR,
        RGN_AND => {
            var out = gdi.Region.init(a);
            defer out.deinit();
            for (dc.clip.items()) |x| for (at.items()) |y| {
                const i = x.intersect(y);
                if (!i.isEmpty()) out.add(i) catch return ERROR;
            };
            dc.clip.copyFrom(&out) catch return ERROR;
        },
        RGN_OR => dc.clip.addRegion(&at) catch return ERROR,
        RGN_DIFF => for (at.items()) |r| dc.clip.subtract(r) catch return ERROR,
        else => return ERROR,
    }
    return kind(&dc.clip);
}

pub fn SelectClipRgn(hdc: HDC, h: HGDIOBJ) callconv(cc) i32 {
    return ExtSelectClipRgn(hdc, h, RGN_DEFAULT);
}

// A copy of the clip (device units), 0 if none was selected
pub fn GetClipRgn(hdc: HDC, h: HGDIOBJ) callconv(cc) i32 {
    const dc = core.dcOf(hdc) orelse return -1;
    const g = regionOf(h) orelse return -1;
    const base = &(dc.base_clip orelse return 0);
    if (dc.clip.area() == base.area()) return 0;
    g.copyFrom(&dc.clip) catch return -1;
    g.offset(-dc.base_ox, -dc.base_oy);
    return 1;
}

// In logical units (the viewport counted)
pub fn IntersectClipRect(hdc: HDC, l: i32, t: i32, r: i32, b: i32) callconv(cc) i32 {
    const dc = core.dcOf(hdc) orelse return ERROR;
    dc.clip.intersect(dc.rect(ordered(l, t, r, b)));
    return kind(&dc.clip);
}

pub fn ExcludeClipRect(hdc: HDC, l: i32, t: i32, r: i32, b: i32) callconv(cc) i32 {
    const dc = core.dcOf(hdc) orelse return ERROR;
    dc.clip.subtract(dc.rect(ordered(l, t, r, b))) catch return ERROR;
    return kind(&dc.clip);
}

pub fn OffsetClipRgn(hdc: HDC, dx: i32, dy: i32) callconv(cc) i32 {
    const dc = core.dcOf(hdc) orelse return ERROR;
    dc.clip.offset(dx, dy);
    if (dc.base_clip) |*b| {
        var out = gdi.Region.init(a);
        defer out.deinit();
        for (dc.clip.items()) |x| for (b.items()) |y| {
            const i = x.intersect(y);
            if (!i.isEmpty()) out.add(i) catch return ERROR;
        };
        dc.clip.copyFrom(&out) catch return ERROR;
    }
    return kind(&dc.clip);
}

// The clip's box in logical units
pub fn GetClipBox(hdc: HDC, out: ?*w.RECT) callconv(cc) i32 {
    const dc = core.dcOf(hdc) orelse return ERROR;
    const o = out orelse return ERROR;
    o.* = if (dc.clip.isEmpty()) .{} else dc.clip.bounds().offset(-dc.ox, -dc.oy);
    return kind(&dc.clip);
}

pub fn PtVisible(hdc: HDC, x: i32, y: i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    return @intFromBool(dc.clip.contains(x + dc.ox, y + dc.oy));
}

pub fn RectVisible(hdc: HDC, r: ?*const w.RECT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const p = dc.rect((r orelse return 0).*);
    for (dc.clip.items()) |c| if (!c.intersect(p).isEmpty()) return 1;
    return 0;
}
