const std = @import("std");
const app = @import("../settings.zig");
const zdos = @import("../zdos/zdos.zig");
const sys = @import("../zdos/system.zig");
const gdi = @import("../zdos/gdi/gdi.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const common = @import("common.zig");
const Edits = common.Edits;
const Geo = common.Geo;
const Page = common.Page;
const Service = common.Service;
const State = common.State;
const addText = common.addText;
const adminOnly = common.adminOnly;
const button = common.button;
const check = common.check;
const max_services = common.max_services;
const servicesPath = common.servicesPath;
const setNote = common.setNote;
const writeEdits = common.writeEdits;

// SERVICES: SERVICES.CFG's NAME=true / false, each shown with
// its task's state; Start and Stop at once

pub fn build(st: *State) void {
    var pb: [40]u8 = undefined;
    const text = app.readFile(servicesPath(&pb), &common.cfg_buf) orelse "";
    var about_line: []const u8 = "";
    var it = std.mem.tokenizeAny(u8, text, "\r\n");
    while (it.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (line.len == 0) continue;
        if (line[0] == '#' or line[0] == ';') {
            about_line = std.mem.trim(u8, line[1..], " \t");
            continue;
        }
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        if (st.service_count == max_services or line[0] == '[') continue;
        const name = std.mem.trim(u8, line[0..eq], " \t");
        if (name.len == 0 or name.len > 32) continue;
        var words = std.mem.tokenizeAny(u8, line[eq + 1 ..], " \t");
        const on = std.ascii.eqlIgnoreCase(words.next() orelse "", "true");
        const rest = std.mem.trim(u8, words.rest(), " \t");
        var sv: Service = .{ .was_on = on };
        sv.name_len = name.len;
        @memcpy(sv.name[0..name.len], name);
        sv.rest_len = @min(rest.len, sv.rest.len);
        @memcpy(sv.rest[0..sv.rest_len], rest[0..sv.rest_len]);
        // "# SSHD: the SSH server (...):" above it:
        if (std.ascii.startsWithIgnoreCase(about_line, name) and about_line.len > name.len and about_line[name.len] == ':') {
            var d = std.mem.trim(u8, about_line[name.len + 1 ..], " ");
            d = d[0 .. std.mem.indexOf(u8, d, " (") orelse d.len];
            d = std.mem.trimRight(u8, d, ":;");
            sv.about_len = @min(d.len, sv.about.len);
            @memcpy(sv.about[0..sv.about_len], d[0..sv.about_len]);
        }
        about_line = "";
        sv.check = check(st, "Enabled", on);
        sv.start = button(st, "Start", false);
        sv.stop = button(st, "Stop", false);
        st.services[st.service_count] = sv;
        st.service_count += 1;
    }
}

// Which services run (the services group: ZDOS's, as root)
pub fn poll(st: *State) void {
    st.polled = zdos.millis();
    for (st.services[0..st.service_count]) |*sv| {
        sv.running = false;
        var i: u32 = 0;
        while (sys.serviceInfo(i)) |inf| : (i += 1) {
            if (std.ascii.eqlIgnoreCase(inf.name[0..inf.name_len], sv.label())) sv.running = inf.task != 0;
        }
        st.get(sv.start).enabled = st.admin and !sv.running;
        st.get(sv.stop).enabled = st.admin and sv.running;
    }
}

// Started and stopped by ZDOS: as root, apart from this session
pub fn startService(st: *State, sv: *const Service) void {
    sys.serviceStart(sv.label()) catch |err| setNote(st, true, "{s}: {s}", .{ sv.label(), zdos.message(err) });
}

pub fn stopService(st: *State, sv: *const Service) void {
    sys.serviceStop(sv.label()) catch |err| setNote(st, true, "{s}: {s}", .{ sv.label(), zdos.message(err) });
}

pub fn applyServices(st: *State) void {
    var e: Edits = .{};
    for (st.services[0..st.service_count]) |*sv| {
        const on = st.get(sv.check).checked;
        if (on == sv.was_on) continue;
        const rest = sv.rest[0..sv.rest_len];
        var vb: [272]u8 = undefined; // "false " and the rest
        e.set(sv.label(), std.fmt.bufPrint(&vb, "{s}{s}{s}", .{ if (on) "true" else "false", if (rest.len > 0) " " else "", rest }) catch continue);
    }
    if (e.count == 0) return;
    var pb: [40]u8 = undefined;
    const path = servicesPath(&pb);
    writeEdits(path, &e) catch |err| return setNote(st, true, "Cannot save {s}: {s}", .{ path, zdos.message(err) });
    for (st.services[0..st.service_count]) |*sv| sv.was_on = st.get(sv.check).checked;
}

pub fn runningMask(st: *State) u32 {
    var m: u32 = 0;
    for (st.services[0..st.service_count], 0..) |sv, i| {
        if (sv.running) m |= @as(u32, 1) << @intCast(i);
    }
    return m;
}

// THE PAGE'S PLACE: its widgets and texts from y0; its height
pub fn place(st: *State, p: Page, g: Geo, y0: i32) i32 {
    const s = app.s;
    const x0 = g.x0;
    const cw = g.cw;
    const rh = g.rh;
    const gap = g.gap;
    var y = y0;
    y = adminOnly(st, p, x0, y, cw, rh);
    const bw = s.px(72);
    for (st.services[0..st.service_count]) |*sv| {
        addText(st, p, Rect.xywh(x0, y, s.px(90), rh), sv.label(), .bold);
        addText(st, p, Rect.xywh(x0 + s.px(90), y, cw - s.px(90), rh), sv.about[0..sv.about_len], .dim);
        y += rh;
        const by = y + @divFloor(rh - s.px(Theme.button_height), 2);
        st.get(sv.check).rect = Rect.xywh(x0, y, s.px(110), rh);
        st.get(sv.start).rect = Rect.xywh(x0 + s.px(120), by, bw, s.px(Theme.button_height));
        st.get(sv.stop).rect = Rect.xywh(x0 + s.px(120) + bw + s.px(8), by, bw, s.px(Theme.button_height));
        sv.status = Rect.xywh(x0 + s.px(120) + 2 * bw + s.px(24), y, s.px(140), rh);
        y += rh + gap;
    }
    if (st.service_count == 0) {
        addText(st, p, Rect.xywh(x0, y, cw, rh), "No services", .dim);
        y += rh;
    }
    return y - y0;
}

// A WIDGET OF THE PAGE CHANGED: what follows from it
pub fn react(st: *State, i: usize) void {
    for (st.services[0..st.service_count]) |*sv| {
        if (i == sv.start) startService(st, sv);
        if (i == sv.stop) stopService(st, sv);
        if (i == sv.start or i == sv.stop) poll(st);
    }
}

// Each service's state: a dot and a word
pub fn draw(st: *State, pc: *gdi.Canvas, f: *gdi.Font) void {
    const t = app.t;
    const s = app.s;
    for (st.services[0..st.service_count]) |*sv| {
        const d = s.px(10);
        const r = sv.status;
        if (r.intersect(st.view).isEmpty()) continue;
        const dot = Rect.xywh(r.left, r.top + @divFloor(r.height() - d, 2), d, d);
        const half = @as(f32, @floatFromInt(d)) / 2;
        pc.fillRound(dot, half, if (sv.running) t.success else 0x000000);
        if (!sv.running) pc.frameRound(dot, half, @floatFromInt(s.line(1)), t.border);
        st.ui.textMid(pc, f, r, dot.right + s.px(8), if (sv.running) "Running" else "Stopped", t.text);
    }
}
