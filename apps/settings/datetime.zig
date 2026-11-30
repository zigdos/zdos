const app = @import("../settings.zig");
const zdos = @import("../zdos/zdos.zig");
const sys = @import("../zdos/system.zig");
const gdi = @import("../zdos/gdi/gdi.zig");

const Rect = gdi.Rect;
const common = @import("common.zig");
const Geo = common.Geo;
const Page = common.Page;
const State = common.State;
const add = common.add;
const addText = common.addText;
const addWrapped = common.addWrapped;
const adminOnly = common.adminOnly;
const setNote = common.setNote;

// DATE AND TIME: the clock's (local time), set at Apply

pub fn build(st: *State) void {
    st.date = add(st, .{ .kind = .date });
    st.time = add(st, .{ .kind = .time });
    nowShown(st);
}

// The clock now in both (the page shown, not yet changed)
pub fn nowShown(st: *State) void {
    const n = zdos.getTime();
    const v = [6]u16{ n.year, n.month, n.day, n.hour, n.minute, n.second };
    st.get(st.date).setStamp(v);
    st.get(st.time).setStamp(v);
    st.date_set = false;
    st.time_set = false;
}

pub fn applyDateTime(st: *State) void {
    const now = zdos.getTime();
    const d = st.get(st.date).stamp;
    const t = st.get(st.time).stamp;
    const v: zdos.Time = .{
        .year = if (st.date_set) d[0] else now.year,
        .month = @intCast(if (st.date_set) d[1] else now.month),
        .day = @intCast(if (st.date_set) d[2] else now.day),
        .hour = @intCast(if (st.time_set) t[3] else now.hour),
        .minute = @intCast(if (st.time_set) t[4] else now.minute),
        .second = @intCast(if (st.time_set) t[5] else now.second),
    };
    sys.setTime(v) catch |err| return setNote(st, true, "The clock: {s}", .{zdos.message(err)});
    nowShown(st);
}

// THE PAGE'S PLACE: its widgets and texts from y0; its height
pub fn place(st: *State, p: Page, g: Geo, y0: i32) i32 {
    const s = app.s;
    const x0 = g.x0;
    const cw = g.cw;
    const rh = g.rh;
    const fh = g.fh;
    const gap = g.gap;
    var y = y0;
    y = adminOnly(st, p, x0, y, cw, rh);
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Date", .bold);
    y += rh;
    st.get(st.date).rect = Rect.xywh(x0, y, s.px(130), fh);
    y += fh + gap + s.px(4);
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Time", .bold);
    y += rh;
    st.get(st.time).rect = Rect.xywh(x0, y, s.px(110), fh);
    y += fh + gap + s.px(4);
    y = addWrapped(st, p, x0, y, cw, rh, "Local time, as ZDOS keeps it; set at Apply.", .dim);
    return y - y0;
}
