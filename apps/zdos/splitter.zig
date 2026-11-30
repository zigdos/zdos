// A SPLITTER for ZDOS's programs: two panes side by side or one above
// the other, the first's size kept in logical pixels. The program
// lays out its panes in panes() and passes its window's events to event.
const std = @import("std");
const gdi = @import("gdi/gdi.zig");
const zwin = @import("zwin.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;

pub const Result = enum { none, redraw, moved };

pub const Splitter = struct {
    rect: Rect = .{}, // the whole area, the program's
    vertical: bool = true, // true: panes left and right
    size: i32 = 200, // the first pane's, logical
    min_first: i32 = 60,
    min_second: i32 = 60,
    hot: bool = false,
    grab: ?i32 = null, // dragged: where in the bar it was taken
    client: ?*zwin.Client = null, // for the pointer's shape

    const bar = 6; // logical: what the mouse takes

    fn along(sp: *const Splitter) i32 {
        return if (sp.vertical) sp.rect.width() else sp.rect.height();
    }

    // The first pane's size in pixels, within the minimums
    fn first(sp: *const Splitter, s: gdi.Scale) i32 {
        const room = sp.along() - s.px(bar);
        const lo = @min(s.px(sp.min_first), room);
        const hi = @max(lo, room - s.px(sp.min_second));
        return std.math.clamp(s.px(sp.size), lo, hi);
    }

    pub fn barRect(sp: *const Splitter, s: gdi.Scale) Rect {
        const f = sp.first(s);
        const r = sp.rect;
        return if (sp.vertical)
            .{ .left = r.left + f, .top = r.top, .right = r.left + f + s.px(bar), .bottom = r.bottom }
        else
            .{ .left = r.left, .top = r.top + f, .right = r.right, .bottom = r.top + f + s.px(bar) };
    }

    // The two panes, the bar between left out
    pub fn panes(sp: *const Splitter, s: gdi.Scale) [2]Rect {
        const b = sp.barRect(s);
        const r = sp.rect;
        return if (sp.vertical)
            .{ .{ .left = r.left, .top = r.top, .right = b.left, .bottom = r.bottom }, .{ .left = b.right, .top = r.top, .right = r.right, .bottom = r.bottom } }
        else
            .{ .{ .left = r.left, .top = r.top, .right = r.right, .bottom = b.top }, .{ .left = r.left, .top = b.bottom, .right = r.right, .bottom = r.bottom } };
    }

    // A line in the bar's middle, the focus colour while held or hot
    pub fn draw(sp: *const Splitter, c: *gdi.Canvas, t: *const Theme, s: gdi.Scale) void {
        const b = sp.barRect(s);
        c.fill(b, t.background);
        const w = s.line(if (sp.hot or sp.grab != null) 2 else 1);
        const line = if (sp.vertical)
            Rect{ .left = b.left + @divFloor(b.width() - w, 2), .top = b.top, .right = b.left + @divFloor(b.width() - w, 2) + w, .bottom = b.bottom }
        else
            Rect{ .left = b.left, .top = b.top + @divFloor(b.height() - w, 2), .right = b.right, .bottom = b.top + @divFloor(b.height() - w, 2) + w };
        c.fill(line, if (sp.grab != null) t.focus else if (sp.hot) gdi.mix(t.border, t.focus, 128) else t.border);
    }

    fn pointer(sp: *const Splitter, on: bool) void {
        const cl = sp.client orelse return;
        cl.setPointer(if (!on) .arrow else if (sp.vertical) .horizontal else .vertical) catch {};
    }

    pub fn event(sp: *Splitter, e: zwin.Event, s: gdi.Scale) Result {
        const K = zwin.EventKind;
        const at = if (sp.vertical) e.x else e.y;
        switch (e.kind) {
            K.mouse_move => {
                if (sp.grab) |g| {
                    const start = if (sp.vertical) sp.rect.left else sp.rect.top;
                    const was = sp.first(s);
                    sp.size = s.logical(at - g - start);
                    sp.size = s.logical(sp.first(s));
                    return if (sp.first(s) != was) .moved else .none;
                }
                const hot = sp.barRect(s).contains(e.x, e.y);
                if (hot == sp.hot) return .none;
                sp.hot = hot;
                sp.pointer(hot);
                return .redraw;
            },
            K.mouse_leave => {
                if (!sp.hot or sp.grab != null) return .none;
                sp.hot = false;
                sp.pointer(false);
                return .redraw;
            },
            K.button_down => {
                if (e.a != 1 or !sp.barRect(s).contains(e.x, e.y)) return .none;
                const b = sp.barRect(s);
                sp.grab = at - (if (sp.vertical) b.left else b.top);
                return .redraw;
            },
            K.button_up => {
                if (sp.grab == null) return .none;
                sp.grab = null;
                if (!sp.barRect(s).contains(e.x, e.y)) {
                    sp.hot = false;
                    sp.pointer(false);
                }
                return .redraw;
            },
            else => return .none,
        }
    }

    // Taking the mouse now (held): the program sends it nothing else
    pub fn holding(sp: *const Splitter) bool {
        return sp.grab != null;
    }
};
