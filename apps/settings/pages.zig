// The settings window: the pages, OK, Cancel and Apply. The user's
// settings go to EXPLORER.CFG through EXPLORER (settings.zig's
// app.config), the network and the services to \CONF\SYSTEM.CFG
// and SERVICES.CFG on the boot drive, the clock to ZDOS: those for
// admins only (others see them greyed).
const std = @import("std");
const app = @import("../settings.zig");
const filedialog = @import("../zdos/filedialog.zig");
const colordialog = @import("../zdos/colordialog.zig");
const zdos = @import("../zdos/zdos.zig");
const users = @import("../zdos/users.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const bar = gdi.scrollbar;
const a = app.a;
const common = @import("common.zig");
const about = @import("about.zig");
const appearance = @import("appearance.zig");
const confirm = @import("confirm.zig");
const display = @import("display.zig");
const wallpaper = @import("wallpaper.zig");
const datetime = @import("datetime.zig");
const filetypes = @import("filetypes.zig");
const keyboard = @import("keyboard.zig");
const mouse = @import("mouse.zig");
const audio = @import("audio.zig");
const network = @import("network.zig");
const services = @import("services.zig");
const sharing = @import("sharing.zig");
const Edits = common.Edits;
const Geo = common.Geo;
const NetPlan = @import("network.zig").NetPlan;
const Page = common.Page;
const State = common.State;
const applyAppearance = @import("appearance.zig").applyAppearance;
const applyDateTime = @import("datetime.zig").applyDateTime;
const applyFileTypes = @import("filetypes.zig").applyFileTypes;
const applyNetwork = @import("network.zig").applyNetwork;
const applyServices = @import("services.zig").applyServices;
const applyWallpaper = @import("wallpaper.zig").applyWallpaper;
const button = common.button;
const most_view = common.most_view;
const networkEdits = @import("network.zig").networkEdits;
const nowShown = @import("datetime.zig").nowShown;
const pad = common.pad;
const pageOf = common.pageOf;
const page_names = common.page_names;
const pages = common.pages;
const poll = @import("services.zig").poll;
const runningMask = @import("services.zig").runningMask;
const setNote = common.setNote;
const side = common.side;
const systemPath = common.systemPath;
const width = common.width;
const writeEdits = common.writeEdits;

// Another SETTINGS started: this one to the front, at the page asked for
pub fn show(name: []const u8) void {
    const st = common.state orelse return;
    if (pageNamed(name)) |p| {
        showPage(st, p);
        paint(st);
    }
    app.client.activate(&st.win) catch {};
}

fn pageNamed(name: []const u8) ?Page {
    var b: [16]u8 = undefined;
    if (name.len > b.len) return null;
    return std.meta.stringToEnum(Page, std.ascii.lowerString(&b, name));
}

pub fn owns(id: u32) bool {
    const st = common.state orelse return false;
    return st.win.id == id;
}

// OPENING: at the page named, else the first

pub fn open(name: []const u8) void {
    if (common.state) |st| {
        app.client.activate(&st.win) catch {};
        return;
    }
    const st = a.create(State) catch return;
    st.* = .{ .win = undefined, .ui = .{ .fonts = &app.fonts, .t = app.t, .s = app.s, .clipboard = &app.client }, .admin = users.isAdmin() };
    const s = app.s;
    st.win = app.client.create("Settings", @divFloor(app.info.width - s.px(width), 2), @divFloor(app.info.height - s.px(480), 2), s.px(width), s.px(480), zwin.Flag.fixed | zwin.Flag.no_minimize | zwin.Flag.no_maximize | zwin.Flag.hidden) catch {
        a.destroy(st);
        return;
    };
    st.ui.window = &st.win;
    common.state = st;
    inline for (0..pages) |p| {
        st.first[p] = st.ui.widgets.items.len;
        switch (@as(Page, @enumFromInt(p))) {
            .about => about.build(st),
            .display => display.build(st),
            .appearance => appearance.build(st),
            .wallpaper => wallpaper.build(st),
            .datetime => datetime.build(st),
            .filetypes => filetypes.build(st),
            .keyboard => keyboard.build(st),
            .mouse => mouse.build(st),
            .audio => audio.build(st),
            .network => network.build(st),
            .sharing => sharing.build(st),
            .services => services.build(st),
        }
        st.end[p] = st.ui.widgets.items.len;
    }
    st.ok = button(st, "OK", true);
    st.cancel = button(st, "Cancel", false);
    st.apply = button(st, "Apply", false);
    st.page_list = st.ui.add(.{ .kind = .list, .flat = true, .sel = 0, .source = .{ .ctx = st, .count = pageCount, .cell = pageCell } });
    // others see the admins' pages, greyed:
    if (!st.admin) for ([_]Page{ .network, .sharing, .services, .datetime }) |p| {
        for (st.first[@intFromEnum(p)]..st.end[@intFromEnum(p)]) |i| {
            if (i != st.dns_more) st.get(i).enabled = false;
        }
    };
    showPage(st, pageNamed(name) orelse .about);
    app.client.show(&st.win, true) catch {};
    paint(st);
}

pub fn close() void {
    if (confirm.isOpen()) confirm.answer(false);
    const st = common.state orelse return;
    filedialog.close();
    colordialog.close();
    wallpaper.preview.drop();
    app.client.destroy(&st.win);
    st.ui.deinit();
    a.destroy(st);
    common.state = null;
    app.quit = true;
}

pub fn pageCount(_: *anyopaque) usize {
    return pages;
}

pub fn pageCell(_: *anyopaque, row: usize, _: usize, _: []u8) []const u8 {
    return page_names[row];
}

// Another page: its own scroll, no other page's message
pub fn showPage(st: *State, p: Page) void {
    st.page = p;
    st.ui.get(st.page_list).sel = @intFromEnum(p);
    st.note_len = 0;
    st.thumb = null;
    if (st.ui.focus) |f| if (pageOf(st, f) != null) st.ui.setFocus(null);
    if (p == .services) poll(st);
    if (p == .datetime and !st.dirty[@intFromEnum(Page.datetime)]) nowShown(st);
    layout(st);
}

// APPLYING: the pages changed since the last time

pub fn apply(st: *State) void {
    st.note_len = 0;
    st.note_bad = false;
    const d = st.dirty;
    st.dirty = @splat(false);
    if (d[@intFromEnum(Page.wallpaper)]) applyWallpaper(st);
    if (d[@intFromEnum(Page.datetime)] and st.admin) applyDateTime(st);
    if (d[@intFromEnum(Page.filetypes)]) applyFileTypes(st);
    if (d[@intFromEnum(Page.services)] and st.admin) applyServices(st);
    // the keyboard, mouse and volume: the user's own (EXPLORER.CFG,
    // applied at their logon); SYSTEM.CFG keeps the defaults:
    var mine = false;
    if (d[@intFromEnum(Page.keyboard)]) mine = keyboard.apply(st) or mine;
    if (d[@intFromEnum(Page.mouse)]) mine = mouse.apply(st) or mine;
    if (d[@intFromEnum(Page.audio)] and st.has_sound) mine = audio.apply(st) or mine;
    if (mine) if (app.config.save()) |err| setNote(st, true, "{s}", .{err});
    var e: Edits = .{ .section = "Network" };
    var plan: NetPlan = .{};
    var net_ok = false;
    if (d[@intFromEnum(Page.network)] and st.admin) {
        net_ok = networkEdits(st, &e, &plan);
        // wrong: the page stays to apply:
        if (!net_ok) st.dirty[@intFromEnum(Page.network)] = true;
    }
    var share_ok = false;
    if (d[@intFromEnum(Page.sharing)] and st.admin) {
        share_ok = sharing.save(st);
        if (!share_ok) st.dirty[@intFromEnum(Page.sharing)] = true;
    }
    // an admin's scale: the logon screen's too (GUISCALE, the
    // default for users without their own):
    if (d[@intFromEnum(Page.appearance)] and st.admin) appearance.adminScale(st, &e);
    if (d[@intFromEnum(Page.audio)] and st.admin) audio.adminRate(st, &e);
    if (d[@intFromEnum(Page.display)]) display.apply(st, &e);
    if (e.count > 0) {
        var pb: [40]u8 = undefined;
        const path = systemPath(&pb);
        writeEdits(path, &e) catch |err| setNote(st, true, "Cannot save {s}: {s}", .{ path, zdos.message(err) });
    }
    if (net_ok and !st.note_bad) applyNetwork(st, &plan);
    if (share_ok and !st.note_bad) sharing.apply(st);
    // the look last, as it lays this window out again:
    if (d[@intFromEnum(Page.appearance)]) applyAppearance(st);
}

// LAYOUT: every page's widgets placed (the hidden ones too), each
// page in the room under the title, scrolled by its own amount; the
// window as tall as the tallest page, within the screen

pub fn layout(st: *State) void {
    const s = app.s;
    const W = s.px(width);
    const top = s.px(pad) + s.px(Theme.heading_size + 18);
    const x0 = s.px(side + pad);
    const g: Geo = .{
        .x0 = x0,
        .cw = W - x0 - s.px(pad) - bar.thickness(s) - s.px(6),
        .rh = s.px(Theme.row_height + 4),
        .fh = s.px(Theme.field_height),
        .gap = s.px(12),
    };
    // the pages' heights first:
    var tallest: i32 = 0;
    for (0..pages) |k| {
        st.text_count = 0;
        st.content[k] = layoutPage(st, @enumFromInt(k), g, 0);
        tallest = @max(tallest, st.content[k]);
    }
    // the room: the tallest page's, not past the screen:
    const bh = s.px(Theme.button_height);
    const below = s.px(8) + g.rh + s.px(4) + bh + s.px(pad);
    const list_h = s.px(12) + @as(i32, pages) * s.px(Theme.row_height) - top;
    const screen_room = app.info.work.height() - top - below - s.px(40);
    const room = @max(list_h, @min(tallest, @min(s.px(most_view), screen_room)));
    st.view = .{ .left = x0, .top = top, .right = W - s.px(pad), .bottom = top + room };
    st.text_count = 0;
    for (0..pages) |k| {
        st.scroll[k] = std.math.clamp(st.scroll[k], 0, @max(0, st.content[k] - room));
        _ = layoutPage(st, @enumFromInt(k), g, top - st.scroll[k]);
    }
    // the shown page's widgets in the room only:
    for (0..pages) |k| {
        for (st.first[k]..st.end[k]) |i| {
            const w = st.get(i);
            w.visible = k == @intFromEnum(st.page) and !w.rect.intersect(st.view).isEmpty();
        }
    }
    if (st.ui.focus) |f| if (!st.get(f).visible) st.ui.setFocus(null);
    // the note, then the buttons, right to left:
    var y = st.view.bottom + s.px(8);
    st.note_rect = Rect.xywh(x0, y, W - x0 - s.px(pad), g.rh);
    y += g.rh + s.px(4);
    const bw = s.px(75);
    var x = W - s.px(pad);
    for ([_]usize{ st.apply, st.cancel, st.ok }) |bi| {
        x -= bw;
        st.get(bi).rect = Rect.xywh(x, y, bw, bh);
        x -= s.px(8);
    }
    const h = y + bh + s.px(pad);
    st.get(st.page_list).rect = .{ .left = s.px(8), .top = s.px(12), .right = s.px(side - 8), .bottom = h - s.px(12) };
    if (st.win.surface.height != h or st.win.surface.width != W) {
        app.client.move(&st.win, @divFloor(app.info.width - W, 2), @divFloor(app.info.height - h, 2), W, h) catch {};
    }
}

pub fn barRect(st: *State) Rect {
    return .{ .left = st.view.right - bar.thickness(app.s), .top = st.view.top, .right = st.view.right, .bottom = st.view.bottom };
}

pub fn scrollBar(st: *State) bar.Bar {
    const k = @intFromEnum(st.page);
    return .{ .min = 0, .max = @max(0, st.content[k] - 1), .page = @intCast(@max(1, st.view.height())), .pos = st.scroll[k] };
}

pub fn scrollTo(st: *State, y: i32) void {
    const k = @intFromEnum(st.page);
    const was = st.scroll[k];
    st.scroll[k] = std.math.clamp(y, 0, @max(0, st.content[k] - st.view.height()));
    if (st.scroll[k] != was) layout(st);
}

// The focused widget into the room (Tab, arrows)
pub fn showFocus(st: *State) void {
    const f = st.ui.focus orelse return;
    if (pageOf(st, f) == null) return;
    const r = st.get(f).rect;
    const k = @intFromEnum(st.page);
    if (r.top < st.view.top) scrollTo(st, st.scroll[k] - (st.view.top - r.top) - app.s.px(4));
    if (r.bottom > st.view.bottom) scrollTo(st, st.scroll[k] + (r.bottom - st.view.bottom) + app.s.px(4));
}

// One page from y; its end
pub fn layoutPage(st: *State, p: Page, g: Geo, y0: i32) i32 {
    return switch (p) {
        .about => about.place(st, p, g, y0),
        .display => display.place(st, p, g, y0),
        .appearance => appearance.place(st, p, g, y0),
        .wallpaper => wallpaper.place(st, p, g, y0),
        .filetypes => filetypes.place(st, p, g, y0),
        .keyboard => keyboard.place(st, p, g, y0),
        .datetime => datetime.place(st, p, g, y0),
        .mouse => mouse.place(st, p, g, y0),
        .audio => audio.place(st, p, g, y0),
        .network => network.place(st, p, g, y0),
        .sharing => sharing.place(st, p, g, y0),
        .services => services.place(st, p, g, y0),
    };
}

// PAINTING: the list and the title, then the page cut to its room,
// then the buttons and the message

pub fn paint(st: *State) void {
    paintIn(st, null);
}

// The window, or only part of it (what a hover changed: drawn and
// shown alone, quicker, no repaint of all seen)
pub fn paintIn(st: *State, part: ?Rect) void {
    const t = app.t;
    const s = app.s;
    st.ui.t = t;
    st.ui.s = s;
    var only = gdi.Region.init(a);
    defer only.deinit();
    if (part) |r| only.set(r) catch return;
    var c = gdi.Canvas.init(&st.win.surface, if (part != null) &only else null);
    const all = st.win.surface.bounds();
    c.fill(all, t.background);
    const f = app.ui() orelse return;
    const bf = app.font(Theme.text_size, 600) orelse f;
    // the pages' list on its panel (a widget, drawn with the buttons):
    c.fill(.{ .right = s.px(side), .bottom = all.bottom }, t.panel);
    const x0 = s.px(side + pad);
    if (app.font(Theme.heading_size, 600)) |hf| {
        app.textIn(&c, hf, Rect.xywh(x0, s.px(pad), all.width() - x0, s.px(Theme.heading_size + 8)), x0, page_names[@intFromEnum(st.page)], t.text);
    }
    // the page, cut to the room:
    var clip = gdi.Region.init(a);
    defer clip.deinit();
    clip.set(if (part) |r| st.view.intersect(r) else st.view) catch return;
    var pc = gdi.Canvas.init(&st.win.surface, &clip);
    const dim = app.font(Theme.text_size, t.text_weight) orelse f;
    for (st.texts[0..st.text_count]) |*x| {
        if (x.page != st.page or x.rect.intersect(st.view).isEmpty()) continue;
        const font = switch (x.style) {
            .bold => bf,
            .dim => dim,
            .plain => f,
        };
        st.ui.textMid(&pc, font, x.rect, x.rect.left, x.text, if (x.style == .dim) t.text_dim else t.text);
    }
    const p = @intFromEnum(st.page);
    st.ui.drawRange(&pc, st.first[p], st.end[p]);
    // the page's own drawing, after its widgets:
    switch (st.page) {
        .keyboard => keyboard.draw(st, &pc, f),
        .mouse => mouse.draw(st, &pc, f),
        .audio => audio.draw(st, &pc, f),
        .wallpaper => wallpaper.draw(st, &pc, dim),
        .services => services.draw(st, &pc, f),
        else => {},
    }
    // the scroll bar, when the page is taller than its room:
    const sb = scrollBar(st);
    if (sb.room() > 0) bar.draw(&c, barRect(st), true, sb, .none, if (st.thumb != null) .thumb else .none, t, s);
    st.ui.drawRange(&c, st.ok, st.ui.widgets.items.len);
    st.ui.drawOverlays(&c);
    if (st.note_len > 0) app.textIn(&c, f, st.note_rect, st.note_rect.left, st.note[0..st.note_len], if (st.note_bad) t.error_ else t.text_dim);
    app.client.present(&st.win, if (part) |r| r.intersect(all) else all) catch {};
}

pub fn relayout() void {
    const st = common.state orelse return;
    st.ui.s = app.s;
    st.ui.t = app.t;
    layout(st);
    paint(st);
}

// The services' states, now and then
pub fn tick() void {
    const st = common.state orelse return;
    if (st.page != .services or zdos.millis() - st.polled < 1500) return;
    const was = runningMask(st);
    poll(st);
    if (runningMask(st) != was) paint(st);
}

// EVENTS

pub fn event(e: zwin.Event) void {
    const st = common.state orelse return;
    const K = zwin.EventKind;
    const M = zdos.Mod;
    switch (e.kind) {
        K.close => return close(),
        K.size => {
            app.client.refresh(&st.win) catch {};
            return paint(st);
        },
        K.wheel => if (st.view.contains(e.x, e.y)) {
            // positive: away from the user, up:
            const d: i32 = @bitCast(e.a);
            scrollTo(st, st.scroll[@intFromEnum(st.page)] - d * 3 * app.s.px(Theme.row_height));
            return paint(st);
        },
        K.button_down => if (e.a == 1) {
            const sb = scrollBar(st);
            const br = barRect(st);
            if (sb.room() > 0 and br.contains(e.x, e.y)) {
                const k = @intFromEnum(st.page);
                const line = app.s.px(Theme.row_height);
                switch (bar.hit(br, true, sb, app.s, e.x, e.y)) {
                    .up => scrollTo(st, st.scroll[k] - line),
                    .down => scrollTo(st, st.scroll[k] + line),
                    .page_up => scrollTo(st, st.scroll[k] - st.view.height()),
                    .page_down => scrollTo(st, st.scroll[k] + st.view.height()),
                    .thumb => st.thumb = e.y - bar.geo(br, true, sb, app.s).thumb.top,
                    .none => {},
                }
                return paint(st);
            }
            // a widget's part out of the room isn't there:
            if (!st.view.contains(e.x, e.y)) {
                const on_button = for ([_]usize{ st.ok, st.cancel, st.apply, st.page_list }) |bi| {
                    if (st.get(bi).rect.contains(e.x, e.y)) break true;
                } else false;
                if (!on_button and st.ui.opened() == null) return;
            }
        },
        K.button_up => if (st.thumb != null) {
            st.thumb = null;
            return paint(st);
        },
        K.mouse_move => {
            if (st.thumb) |grab| {
                const br = barRect(st);
                const g = bar.geo(br, true, scrollBar(st), app.s);
                scrollTo(st, bar.posAt(br, true, scrollBar(st), app.s, e.y - grab - g.track.top));
                return paint(st);
            }
        },
        K.key_down => {
            const ctrl = e.b & (M.left_ctrl | M.right_ctrl) != 0;
            const shift = e.b & (M.left_shift | M.right_shift) != 0;
            // Ctrl+Tab, Ctrl+Page Down: the next page:
            const step: ?i32 = if (ctrl and e.a == 0x0F) (if (shift) -1 else 1) else if (ctrl and e.a == 0xE051) 1 else if (ctrl and e.a == 0xE049) -1 else null;
            if (step) |d| {
                const n: i32 = pages;
                showPage(st, @enumFromInt(@as(usize, @intCast(@mod(@as(i32, @intFromEnum(st.page)) + d, n)))));
                return paint(st);
            }
        },
        else => {},
    }
    const result = st.ui.event(e);
    if (e.kind == K.key_down) showFocus(st);
    switch (result) {
        .none => if (e.kind == K.key_down) paint(st),
        .redraw => if (st.ui.takeHover()) |r| paintIn(st, r) else paint(st),
        .activate, .header => paint(st),
        .enter => finish(st, true),
        .escape => finish(st, false),
        .changed => |i| {
            if (i == st.page_list) {
                if (st.ui.get(i).sel) |k| showPage(st, @enumFromInt(k));
            } else touched(st, i);
            paint(st);
        },
        .pressed => |i| {
            if (i == st.ok) return finish(st, true);
            if (i == st.cancel) return finish(st, false);
            if (i == st.apply) {
                apply(st);
                if (common.state != null) paint(st);
                return;
            }
            touched(st, i);
            if (common.state != null) paint(st);
        },
    }
}

// A widget changed: its page to apply, and what follows from it
pub fn touched(st: *State, i: usize) void {
    const p = pageOf(st, i) orelse return;
    st.dirty[@intFromEnum(p)] = true;
    if (i == st.date) st.date_set = true;
    if (i == st.time) st.time_set = true;
    switch (p) {
        .wallpaper => wallpaper.react(st, i),
        .filetypes => filetypes.react(st, i),
        .keyboard => keyboard.react(st, i),
        .network => network.react(st, i),
        .sharing => sharing.react(st, i),
        .services => services.react(st, i),
        .audio => audio.react(st, i),
        else => {},
    }
}

pub fn finish(st: *State, ok: bool) void {
    if (ok) {
        apply(st);
        // a problem shown, the window stays:
        if (common.state != null and st.note_bad) return paint(st);
        // the new display settings to answer for:
        if (confirm.isOpen()) {
            st.closing = true;
            return paint(st);
        }
    }
    close();
}
