const std = @import("std");
const app = @import("../settings.zig");
const zdos = @import("../zdos/zdos.zig");
const sys = @import("../zdos/system.zig");
const gdi = @import("../zdos/gdi/gdi.zig");

const Rect = gdi.Rect;
const common = @import("common.zig");
const Geo = common.Geo;
const Page = common.Page;
const State = common.State;
const addText = common.addText;
const check = common.check;
const max_layouts = common.max_layouts;
const setNote = common.setNote;

// KEYBOARD: the layouts loaded, in their order (the first one
// active at startup); a check box per layout ZDOS has

pub fn build(st: *State) void {
    var lb: [64]u8 = undefined;
    const loaded = sys.keybLoaded(&lb) catch "";
    var it = std.mem.tokenizeAny(u8, loaded, ", ");
    while (it.next()) |w| addOrder(st, w);
    var i: u32 = 0;
    while (i < sys.keybCount() and st.layout_count < max_layouts) : (i += 1) {
        var nb: [8]u8 = undefined;
        const name = sys.keybName(i, &nb) orelse break;
        st.layouts[st.layout_count] = check(st, name, inOrder(st, name) != null);
        st.layout_count += 1;
    }
}

pub fn inOrder(st: *State, name: []const u8) ?usize {
    for (0..st.order_count) |k| {
        if (std.ascii.eqlIgnoreCase(st.order[k][0..st.order_len[k]], name)) return k;
    }
    return null;
}

pub fn addOrder(st: *State, name: []const u8) void {
    if (st.order_count == st.order.len or inOrder(st, name) != null) return;
    const n = @min(name.len, 8);
    _ = std.ascii.upperString(st.order[st.order_count][0..n], name[0..n]);
    st.order_len[st.order_count] = n;
    st.order_count += 1;
}

pub fn removeOrder(st: *State, name: []const u8) void {
    const k = inOrder(st, name) orelse return;
    var j = k;
    while (j + 1 < st.order_count) : (j += 1) {
        st.order[j] = st.order[j + 1];
        st.order_len[j] = st.order_len[j + 1];
    }
    st.order_count -= 1;
}

pub fn orderText(st: *State, buf: []u8) []const u8 {
    var n: usize = 0;
    for (0..st.order_count) |k| {
        const w = st.order[k][0..st.order_len[k]];
        if (n + w.len + 1 > buf.len) break;
        if (k > 0) {
            buf[n] = ',';
            n += 1;
        }
        @memcpy(buf[n..][0..w.len], w);
        n += w.len;
    }
    return buf[0..n];
}

// THE PAGE'S PLACE: its widgets and texts from y0; its height
pub fn place(st: *State, p: Page, g: Geo, y0: i32) i32 {
    const s = app.s;
    const x0 = g.x0;
    const cw = g.cw;
    const rh = g.rh;
    const gap = g.gap;
    var y = y0;
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Loaded layouts", .bold);
    y += rh;
    st.order_rect = Rect.xywh(x0, y, cw, rh);
    y += rh + gap;
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Available", .bold);
    y += rh;
    const cols = 6;
    const colw = @divFloor(cw, cols);
    for (st.layouts[0..st.layout_count], 0..) |ci, i| {
        const col: i32 = @intCast(i % cols);
        const row: i32 = @intCast(i / cols);
        st.get(ci).rect = Rect.xywh(x0 + col * colw, y + row * rh, colw - s.px(4), rh);
    }
    y += @as(i32, @intCast((st.layout_count + cols - 1) / cols)) * rh + gap;
    return y - y0;
}

// A WIDGET OF THE PAGE CHANGED: what follows from it
pub fn react(st: *State, i: usize) void {
    for (st.layouts[0..st.layout_count]) |ci| {
        if (ci != i) continue;
        const w = st.get(ci);
        if (w.checked) addOrder(st, w.value()) else removeOrder(st, w.value());
    }
}

// The layouts loaded, in their order
pub fn draw(st: *State, pc: *gdi.Canvas, f: *gdi.Font) void {
    var b: [140]u8 = undefined;
    const list = orderText(st, &b);
    st.ui.textMid(pc, f, st.order_rect, st.order_rect.left, if (list.len > 0) list else "none", app.t.text);
}

// The order as loaded now; true: the user's to save
pub fn apply(st: *State) bool {
    var b: [130]u8 = undefined;
    const list = orderText(st, &b);
    if (list.len == 0) {
        setNote(st, true, "At least one keyboard layout", .{});
        return false;
    }
    sys.keybSetLoaded(list) catch |err| {
        setNote(st, true, "Keyboard: {s}", .{zdos.message(err)});
        return false;
    };
    app.config.setKeyb(list);
    return true;
}
