const std = @import("std");
const app = @import("../settings.zig");
const zdos = @import("../zdos/zdos.zig");
const gfx = @import("../zdos/gfx.zig");
const sys = @import("../zdos/system.zig");
const gdi = @import("../zdos/gdi/gdi.zig");

const Rect = gdi.Rect;
const common = @import("common.zig");
const confirm = @import("confirm.zig");
const pages = @import("pages.zig");
const Edits = common.Edits;
const Geo = common.Geo;
const Page = common.Page;
const State = common.State;
const add = common.add;
const addText = common.addText;
const addWrapped = common.addWrapped;
const adminOnly = common.adminOnly;
const setNote = common.setNote;

// DISPLAY: resolution and refresh rate, changed at once by a GPU
// driver that can and undone without an answer (confirm.zig); else
// the resolution by RESOLUTION= at the next start

pub fn build(st: *State) void {
    var pb: [64]u8 = undefined;
    const platform = zdos.getVar("PLATFORM", &pb) orelse "";
    st.bios = std.ascii.startsWithIgnoreCase(platform, "bios");
    st.switches = gfx.canSetMode();
    const list = gfx.modes(&st.modes);
    for (list, 0..) |m, i| {
        st.mode_items[i] = std.fmt.bufPrint(&st.mode_text[i], "{d}x{d}", .{ m.width, m.height }) catch "";
    }
    st.mode = add(st, .{ .kind = .dropdown, .items = st.mode_items[0..list.len], .sel = indexOf(list, wanted(st)) });
    st.get(st.mode).enabled = list.len > 0 and !st.bios and (st.switches or st.admin);
    const rates = sys.refreshRates(&st.rates);
    st.rate_count = rates.len;
    if (rates.len < 2) return;
    for (rates, 0..) |r, i| st.hz_items[i] = std.fmt.bufPrint(&st.hz_text[i], "{d} Hz", .{r}) catch "";
    st.hz = add(st, .{ .kind = .dropdown, .items = st.hz_items[0..rates.len], .sel = std.mem.indexOfScalar(u32, rates, sys.refreshRate()) });
}

fn indexOf(list: []const gfx.ScreenSize, want: ?gfx.ScreenSize) ?usize {
    const w = want orelse return null;
    for (list, 0..) |m, i| if (m.width == w.width and m.height == w.height) return i;
    return null;
}

fn now() ?gfx.ScreenSize {
    const s = gfx.screen() catch return null;
    return .{ .width = s.width, .height = s.height };
}

// The size after the next start, if it differs from the current one
fn wanted(st: *State) ?gfx.ScreenSize {
    if (st.switches or st.bios) return now();
    var pb: [40]u8 = undefined;
    const text = app.readFile(common.systemPath(&pb), &common.cfg_buf) orelse return now();
    const v = common.cfgValue(text, "RESOLUTION") orelse return now();
    const x = std.mem.indexOfAny(u8, v, "xX") orelse return now();
    return .{
        .width = std.fmt.parseInt(u32, v[0..x], 10) catch return now(),
        .height = std.fmt.parseInt(u32, v[x + 1 ..], 10) catch return now(),
    };
}

pub fn apply(st: *State, e: *Edits) void {
    if (confirm.isOpen()) return;
    const w = st.get(st.mode);
    if (w.enabled) if (w.sel) |i| {
        if (st.switches) switchMode(st, i) else {
            setNote(st, false, "The resolution changes after a restart", .{});
            e.section = "Display";
            e.set("RESOLUTION", st.mode_items[i]);
        }
    };
    switchRate(st);
    if (old_mode == null and old_rate == null) return;
    app.info = app.client.info() catch app.info;
    if (!confirm.open(app.host(), &answered)) answered(false);
}

// UNTIL THE ANSWER: what to go back to
var old_mode: ?gfx.ScreenSize = null;
var old_rate: ?u32 = null;

fn switchMode(st: *State, i: usize) void {
    const m = st.modes[i];
    const was = now() orelse return;
    if (was.width == m.width and was.height == m.height) return;
    gfx.setMode(m.width, m.height) catch |err| return setNote(st, true, "{s}: {s}", .{ st.mode_items[i], zdos.message(err) });
    old_mode = was;
}

fn switchRate(st: *State) void {
    if (st.rate_count < 2) return;
    const i = st.get(st.hz).sel orelse return;
    const was = sys.refreshRate();
    if (st.rates[i] == was) return;
    if (!sys.setRefreshRate(st.rates[i])) return setNote(st, true, "The display doesn't take {s}", .{st.hz_items[i]});
    old_rate = was;
}

fn answered(keep: bool) void {
    const mode = old_mode;
    const rate = old_rate;
    old_mode = null;
    old_rate = null;
    if (!keep) {
        if (rate) |r| _ = sys.setRefreshRate(r);
        if (mode) |m| gfx.setMode(m.width, m.height) catch {};
    }
    const st = common.state orelse return;
    if (keep) save(st, mode != null, rate != null);
    st.get(st.mode).sel = indexOf(gfx.modes(&st.modes), wanted(st));
    if (st.rate_count >= 2) st.get(st.hz).sel = std.mem.indexOfScalar(u32, st.rates[0..st.rate_count], sys.refreshRate());
    if (st.closing and !st.note_bad) {
        st.closing = false;
        return pages.close();
    }
    st.closing = false;
    pages.relayout();
}

fn save(st: *State, mode: bool, rate: bool) void {
    if (!st.admin) return;
    var e: Edits = .{ .section = "Display" };
    if (mode) if (st.get(st.mode).sel) |i| e.set("RESOLUTION", st.mode_items[i]);
    if (rate) {
        var b: [12]u8 = undefined;
        e.set("REFRESH", std.fmt.bufPrint(&b, "{d}", .{sys.refreshRate()}) catch return);
    }
    var pb: [40]u8 = undefined;
    const path = common.systemPath(&pb);
    common.writeEdits(path, &e) catch |err| setNote(st, true, "Cannot save {s}: {s}", .{ path, zdos.message(err) });
}

// LAYOUT: widgets and texts from y0; returns the height
pub fn place(st: *State, p: Page, g: Geo, y0: i32) i32 {
    const s = app.s;
    var y = y0;
    addText(st, p, Rect.xywh(g.x0, y, g.cw, g.rh), "Resolution", .bold);
    y += g.rh;
    st.get(st.mode).rect = Rect.xywh(g.x0, y, s.px(140), g.fh);
    if (now()) |n| {
        const text = std.fmt.bufPrint(&st.mode_now, "Now {d}x{d}", .{ n.width, n.height }) catch "";
        addText(st, p, Rect.xywh(g.x0 + s.px(152), y, g.cw - s.px(152), g.fh), text, .dim);
    }
    y += g.fh + s.px(6);
    if (st.bios) {
        y = addWrapped(st, p, g.x0, y, g.cw, g.rh, "The BIOS edition chooses the mode itself.", .dim);
    } else if (!st.switches) {
        y = adminOnly(st, p, g.x0, y, g.cw, g.rh);
        y = addWrapped(st, p, g.x0, y, g.cw, g.rh, "A new resolution takes effect after a restart: only the firmware can switch this screen.", .dim);
    } else {
        y = addWrapped(st, p, g.x0, y, g.cw, g.rh, if (st.admin) "Changes at once." else "Changes at once, until the next start: only administrators (ADMINS) can keep it.", .dim);
    }
    y += g.gap;
    if (st.rate_count >= 2 or sys.knowsRefreshRate()) {
        addText(st, p, Rect.xywh(g.x0, y, g.cw, g.rh), "Refresh rate", .bold);
        y += g.rh;
        if (st.rate_count >= 2) {
            st.get(st.hz).rect = Rect.xywh(g.x0, y, s.px(140), g.fh);
            y += g.fh;
        } else {
            const text = std.fmt.bufPrint(&st.hz_now, "{d} Hz, set by the firmware", .{sys.refreshRate()}) catch "";
            addText(st, p, Rect.xywh(g.x0, y, g.cw, g.rh), text, .plain);
            y += g.rh;
        }
        y += g.gap;
    }
    addText(st, p, Rect.xywh(g.x0, y, g.cw, g.rh), "Graphics", .bold);
    y += g.rh;
    addText(st, p, Rect.xywh(g.x0, y, g.cw, g.rh), sys.gpuName() orelse "No GPU driver: the CPU draws", .plain);
    y += g.rh;
    return y - y0;
}
