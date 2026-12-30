// SETTINGS' SHARED PARTS: the pages, the state, the widgets' helpers,
// the .CFG files' editing
const std = @import("std");
const app = @import("../settings.zig");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");
const uikit = @import("../zdos/ui.zig");
const gfx = @import("../zdos/gfx.zig");
const assoc = zdos.assoc;

const Rect = gdi.Rect;
const Widget = uikit.Widget;
const a = app.a;
const preview = @import("wallpaper.zig").preview;

pub const Page = enum { about, display, appearance, wallpaper, datetime, filetypes, keyboard, mouse, audio, network, sharing, services };
pub const page_names = [_][]const u8{ "About", "Display", "Appearance", "Wallpaper", "Date and time", "File types", "Keyboard", "Mouse", "Audio", "Network", "File Sharing", "Services" };
pub const pages = page_names.len;

// Logical sizes
pub const width = 650;
pub const side = 144; // the pages' list
pub const pad = 14;
pub const ip_width = 134; // an address field
pub const most_view = 310; // a page's room at most, then it scrolls

pub const max_lines = 28;
pub const max_texts = 1400;
pub const max_cards = 8;
pub const max_services = 128;
pub const max_layouts = 64;
pub const max_types = 160;
pub const add_ext = max_types; // st.choosing: the new extension's
pub const add_proto = max_types + 1;
pub const none = std.math.maxInt(usize);

pub const swatches = [_]u32{ 0x1F3A5F, 0x2B4C3A, 0x4A2E40, 0x3A3A3A, 0x5B7FA6, 0x7A9A6A, 0xB8A688, 0x0E0E0E };

pub const Style = enum { plain, bold, dim };

// What a page shows besides its widgets, placed by layout
pub const Text = struct { page: Page, rect: Rect, text: []const u8, style: Style };

pub const Line = struct {
    label: [24]u8 = undefined,
    label_len: usize = 0,
    value: [160]u8 = undefined,
    value_len: usize = 0,
    heading: bool = false,
};

pub const Card = struct {
    number: u8,
    name: [48]u8 = undefined,
    name_len: usize = 0,
    extra: [64]u8 = undefined, // NETn='s words kept (a MAC)
    extra_len: usize = 0,
    own_line: bool = false, // NETn= rather than IPV4= ...
    running: bool = false, // an interface now
    dhcp: usize = none,
    ip: usize = none,
    mask: usize = none,
    router: usize = none,
};

// An extension's or protocol's program, as listed or changed here
pub const TypeRow = struct {
    entry: assoc.Entry = .{},
    protocol: bool = false,
    used: bool = false,
    listed: bool = false, // in the registry already
    state: enum { same, changed, removed } = .same,
    program: [300]u8 = undefined, // the command's program
    program_len: usize = 0,
    detail: [400]u8 = undefined, // its path, whose class, whose hive
    detail_len: usize = 0,
    change: usize = none,
    remove: usize = none,

    pub fn programName(r: *const TypeRow) []const u8 {
        return std.fs.path.basenameWindows(r.program[0..r.program_len]);
    }
};

pub const Service = struct {
    name: [32]u8 = undefined,
    name_len: usize = 0,
    rest: [256]u8 = undefined, // after true / false: scheduling, -c arguments
    rest_len: usize = 0,
    about: [80]u8 = undefined,
    about_len: usize = 0,
    was_on: bool = false,
    running: bool = false,
    check: usize = none,
    start: usize = none,
    stop: usize = none,
    status: Rect = .{},

    pub fn label(sv: *const Service) []const u8 {
        return sv.name[0..sv.name_len];
    }
};

pub const State = struct {
    win: zwin.Window,
    ui: uikit.Ui,
    page: Page = .about,
    page_list: usize = 0, // the pages' list (left)
    dirty: [pages]bool = @splat(false),
    first: [pages]usize = @splat(0), // each page's widgets
    end: [pages]usize = @splat(0),
    ok: usize = none,
    cancel: usize = none,
    apply: usize = none,
    note: [200]u8 = undefined,
    note_len: usize = 0,
    note_bad: bool = false,
    note_rect: Rect = .{},
    texts: [max_texts]Text = undefined,
    text_count: usize = 0,
    // the pages' room, how far each is scrolled, how tall it is
    view: Rect = .{},
    scroll: [pages]i32 = @splat(0),
    content: [pages]i32 = @splat(0),
    thumb: ?i32 = null, // the scroll bar's thumb held, at this offset
    // about
    lines: [max_lines]Line = undefined,
    line_count: usize = 0,
    // display
    modes: [64]gfx.ScreenSize = undefined,
    mode_text: [64][16]u8 = undefined,
    mode_items: [64][]const u8 = undefined,
    mode: usize = none, // a dropdown
    mode_now: [32]u8 = undefined,
    switches: bool = false, // at once, by the GPU driver
    bios: bool = false,
    rates: [16]u32 = undefined, // refresh rates to choose
    rate_count: usize = 0,
    hz: usize = none, // a dropdown
    hz_text: [16][12]u8 = undefined,
    hz_items: [16][]const u8 = undefined,
    hz_now: [40]u8 = undefined,
    closing: bool = false, // OK pressed, waiting for confirm.zig
    // appearance
    themes: [2]usize = undefined,
    scales: [gdi.dpis.len]usize = undefined,
    places: [2]usize = undefined,
    // wallpaper
    walls: [3]usize = undefined,
    color: usize = none,
    pick: usize = none, // the color's box: the chooser
    swatch: [swatches.len]usize = undefined,
    picture: usize = none,
    browse: usize = none,
    fit: usize = 0, // the picture's fit (a dropdown)
    preview: Rect = .{},
    // file types
    types: [max_types]TypeRow = undefined,
    type_count: usize = 0,
    add_ext: usize = none, // the new one's field and button
    add_ext_go: usize = none,
    add_proto: usize = none,
    add_proto_go: usize = none,
    choosing: usize = 0, // the row the program chooser is for
    // keyboard
    layouts: [max_layouts]usize = undefined,
    layout_count: usize = 0,
    order: [16][8]u8 = undefined,
    order_len: [16]usize = undefined,
    order_count: usize = 0,
    order_rect: Rect = .{},
    // date and time: which of them was changed (the other one now's)
    date: usize = none,
    time: usize = none,
    date_set: bool = false,
    time_set: bool = false,
    // mouse, audio
    speed: usize = none,
    speed_rect: Rect = .{},
    volume: usize = none,
    volume_rect: Rect = .{},
    has_sound: bool = false,
    mixer: usize = none, // MIXER=
    rate: usize = none, // SOUNDRATE= (a dropdown)
    rate_items: [8][]const u8 = undefined,
    rate_other: [16]u8 = undefined, // SYSTEM.CFG's own, after the offered
    rate_other_len: usize = 0,
    rate_label: [32]u8 = undefined,
    output: usize = none, // SNDOUTPUT= (a dropdown)
    has_input: bool = false,
    input: usize = none, // SNDINPUT= (a dropdown)
    level: usize = none, // RECVOLUME=
    level_rect: Rect = .{},
    // ADMINS' (root's too): the network, the services, the clock
    admin: bool = false,
    // network
    cards: [max_cards]Card = undefined,
    card_count: usize = 0,
    dns: [8]usize = undefined, // 2 shown, 6 behind dns_more
    dns_auto: usize = none, // "From DHCP": no DNS=
    dns_more: usize = none,
    dns_open: bool = false,
    sharing: @import("sharing.zig").Sharing = .{},
    // services
    services: [max_services]Service = undefined,
    service_count: usize = 0,
    polled: u64 = 0,

    pub fn get(st: *State, i: usize) *Widget {
        return st.ui.get(i);
    }

    pub fn text(st: *State, i: usize) []const u8 {
        return st.ui.get(i).value();
    }
};

pub var state: ?*State = null;

pub fn add(st: *State, w: Widget) usize {
    return st.ui.add(w);
}

pub fn button(st: *State, label: []const u8, default: bool) usize {
    var w: Widget = .{ .kind = .button, .default = default };
    w.set(label);
    return add(st, w);
}

pub fn radio(st: *State, group: u8, label: []const u8, checked: bool) usize {
    var w: Widget = .{ .kind = .radio, .group = group, .checked = checked };
    w.set(label);
    return add(st, w);
}

pub fn check(st: *State, label: []const u8, checked: bool) usize {
    var w: Widget = .{ .kind = .check, .checked = checked };
    w.set(label);
    return add(st, w);
}

pub fn field(st: *State, value: []const u8) usize {
    var w: Widget = .{ .kind = .field };
    w.set(value);
    return add(st, w);
}

pub fn address(st: *State, value: []const u8) usize {
    var w: Widget = .{ .kind = .ipv4 };
    w.setAddress(value);
    return add(st, w);
}

pub fn slider(st: *State, min: i32, max: i32, step: i32, pos: i32) usize {
    return add(st, .{ .kind = .slider, .min = min, .max = max, .step = step, .pos = pos });
}

pub fn pageOf(st: *State, i: usize) ?Page {
    for (0..pages) |k| {
        if (i >= st.first[k] and i < st.end[k]) return @enumFromInt(k);
    }
    return null;
}

pub fn setNote(st: *State, bad: bool, comptime fmt: []const u8, args: anytype) void {
    const n = std.fmt.bufPrint(&st.note, fmt, args) catch st.note[0..0];
    st.note_len = n.len;
    st.note_bad = bad;
}

pub const max_cfg = 16 * 1024;
pub var cfg_buf: [max_cfg]u8 = undefined;
pub var out_buf: std.ArrayListUnmanaged(u8) = .empty;

pub fn systemPath(buf: []u8) []const u8 {
    return std.fmt.bufPrint(buf, "{c}:\\CONF\\SYSTEM.CFG", .{app.drive}) catch "";
}

pub fn servicesPath(buf: []u8) []const u8 {
    return std.fmt.bufPrint(buf, "{c}:\\CONF\\SERVICES.CFG", .{app.drive}) catch "";
}

// The last #NAME= line's value (kept, see kept)
pub fn keptValue(text: []const u8, name: []const u8) ?[]const u8 {
    var found: ?[]const u8 = null;
    var it = std.mem.tokenizeAny(u8, text, "\r\n");
    while (it.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (!kept(line)) continue;
        const eq = std.mem.indexOfScalar(u8, line, '=').?;
        if (!std.ascii.eqlIgnoreCase(line[1..eq], name)) continue;
        found = std.mem.trim(u8, line[eq + 1 ..], " \t\"");
    }
    return found;
}

// The last NAME= line's value (as ZDOS reads them), quotes taken off
pub fn cfgValue(text: []const u8, name: []const u8) ?[]const u8 {
    var found: ?[]const u8 = null;
    var it = std.mem.tokenizeAny(u8, text, "\r\n");
    while (it.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (line.len == 0 or line[0] == '#' or line[0] == ';' or line[0] == '[') continue;
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, line[0..eq], " \t"), name)) continue;
        found = std.mem.trim(u8, std.mem.trim(u8, line[eq + 1 ..], " \t"), "\"");
    }
    return found;
}

// EDITING THE .CFG FILES: each key's first line set and the others
// dropped, or all dropped (null);
// a new one at its section's end ("": the file's)

pub const Edits = struct {
    keys: [24][32]u8 = undefined,
    key_len: [24]usize = undefined,
    values: [24]?[]const u8 = undefined,
    sections: [24][]const u8 = undefined,
    done: [24]bool = undefined,
    off: [24]bool = undefined, // written as #KEY= (kept, not used)
    keeps: [24]bool = undefined, // its #KEY= line is its own too
    store: [2048]u8 = undefined,
    used: usize = 0,
    count: usize = 0,
    section: []const u8 = "", // the next ones'

    pub fn set(e: *Edits, key: []const u8, value: ?[]const u8) void {
        if (e.count == e.keys.len or key.len > 32) return;
        const i = e.count;
        @memcpy(e.keys[i][0..key.len], key);
        e.key_len[i] = key.len;
        e.sections[i] = e.section;
        e.done[i] = false;
        e.off[i] = false;
        e.keeps[i] = false;
        e.values[i] = null;
        if (value) |v| {
            if (e.used + v.len > e.store.len) return;
            @memcpy(e.store[e.used..][0..v.len], v);
            e.values[i] = e.store[e.used..][0..v.len];
            e.used += v.len;
        }
        e.count += 1;
    }

    // As set; its #KEY= line replaced too; off: written so
    // (a value kept for later), else used
    pub fn setKept(e: *Edits, key: []const u8, value: ?[]const u8, off: bool) void {
        e.set(key, value);
        if (e.count == 0) return;
        e.off[e.count - 1] = off;
        e.keeps[e.count - 1] = true;
    }

    pub fn find(e: *Edits, key: []const u8) ?usize {
        for (0..e.count) |i| {
            if (std.ascii.eqlIgnoreCase(e.keys[i][0..e.key_len[i]], key)) return i;
        }
        return null;
    }

    pub fn line(e: *Edits, i: usize, out: *std.ArrayListUnmanaged(u8), eol: []const u8) !void {
        e.done[i] = true;
        const v = e.values[i] orelse return;
        if (e.off[i]) try out.append(a, '#');
        try out.appendSlice(a, e.keys[i][0..e.key_len[i]]);
        try out.append(a, '=');
        try out.appendSlice(a, v);
        try out.appendSlice(a, eol);
    }

    // Those of section not yet written
    pub fn rest(e: *Edits, section: []const u8, out: *std.ArrayListUnmanaged(u8), eol: []const u8) !void {
        for (0..e.count) |i| {
            if (!e.done[i] and std.ascii.eqlIgnoreCase(e.sections[i], section)) try e.line(i, out, eol);
        }
    }

    pub fn pending(e: *Edits, section: []const u8) bool {
        for (0..e.count) |i| {
            if (!e.done[i] and e.values[i] != null and std.ascii.eqlIgnoreCase(e.sections[i], section)) return true;
        }
        return false;
    }
};

// "#KEY=...": a value set aside here (not "# KEY=", an example)
pub fn kept(line: []const u8) bool {
    if (line.len < 3 or line[0] != '#' or !std.ascii.isAlphabetic(line[1])) return false;
    const eq = std.mem.indexOfScalar(u8, line, '=') orelse return false;
    for (line[1..eq]) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '_') return false;
    return true;
}

pub fn rewrite(src: []const u8, e: *Edits, out: *std.ArrayListUnmanaged(u8)) !void {
    const eol: []const u8 = if (std.mem.indexOf(u8, src, "\r\n") != null) "\r\n" else "\n";
    out.clearRetainingCapacity();
    var section: []const u8 = "";
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |raw0| {
        if (lines.peek() == null and raw0.len == 0) break;
        const raw = std.mem.trimRight(u8, raw0, "\r");
        const line = std.mem.trim(u8, raw, " \t");
        if (line.len > 0 and line[0] == '[') {
            // the section's new keys before the next one:
            if (section.len > 0) try e.rest(section, out, eol);
            section = std.mem.trim(u8, line[1 .. std.mem.indexOfScalar(u8, line, ']') orelse line.len], " ");
        } else if (line.len > 0 and line[0] != ';' and (line[0] != '#' or kept(line))) {
            const body = if (line[0] == '#') line[1..] else line;
            if (std.mem.indexOfScalar(u8, body, '=')) |eq| {
                if (e.find(std.mem.trim(u8, body[0..eq], " \t"))) |i| {
                    if (line[0] != '#' or e.keeps[i]) {
                        if (!e.done[i]) try e.line(i, out, eol);
                        continue;
                    }
                }
            }
        }
        try out.appendSlice(a, raw);
        try out.appendSlice(a, eol);
    }
    try e.rest(section, out, eol);
    // the others under their sections' new headers:
    for (0..e.count) |i| {
        const sec = e.sections[i];
        if (sec.len == 0 or !e.pending(sec)) continue;
        try out.appendSlice(a, "[");
        try out.appendSlice(a, sec);
        try out.appendSlice(a, "]");
        try out.appendSlice(a, eol);
        try e.rest(sec, out, eol);
    }
    try e.rest("", out, eol);
}

pub var scale_buf: [8]u8 = undefined;

pub fn writeEdits(path: []const u8, e: *Edits) zdos.Error!void {
    const src = app.readFile(path, &cfg_buf) orelse "";
    if (src.len == cfg_buf.len) return error.OutOfMemory;
    rewrite(src, e, &out_buf) catch return error.OutOfMemory;
    const f = try zdos.open(path, .write);
    f.writeAll(out_buf.items) catch |err| {
        f.close();
        return err;
    };
    try f.closeChecked();
}

pub fn addText(st: *State, p: Page, r: Rect, text: []const u8, style: Style) void {
    if (st.text_count == max_texts) return;
    st.texts[st.text_count] = .{ .page = p, .rect = r, .text = text, .style = style };
    st.text_count += 1;
}

// Admins' pages for others: a line saying so, the rest greyed
pub fn adminOnly(st: *State, p: Page, x0: i32, y: i32, cw: i32, rh: i32) i32 {
    if (st.admin) return y;
    return addWrapped(st, p, x0, y, cw, rh, "Only administrators (ADMINS) can change these settings.", .dim) + app.s.px(6);
}

// text in lines of at most w pixels, broken at spaces where it can
pub fn addWrapped(st: *State, p: Page, x: i32, y: i32, w: i32, rh: i32, text: []const u8, style: Style) i32 {
    const f = app.ui() orelse {
        addText(st, p, Rect.xywh(x, y, w, rh), text, style);
        return y + rh;
    };
    var rest = text;
    var at = y;
    while (true) {
        if (f.measure(rest) <= w or rest.len == 0) {
            addText(st, p, Rect.xywh(x, at, w, rh), rest, style);
            return at + rh;
        }
        // the longest part that fits, at a space if there is one:
        var cut: usize = 0;
        var space: usize = 0;
        var k: usize = 1;
        while (k <= rest.len) : (k += 1) {
            if (k < rest.len and rest[k] & 0xC0 == 0x80) continue;
            if (f.measure(rest[0..k]) > w) break;
            cut = k;
            if (k < rest.len and rest[k] == ' ') space = k;
        }
        if (space > 0) cut = space;
        if (cut == 0) cut = 1;
        addText(st, p, Rect.xywh(x, at, w, rh), rest[0..cut], style);
        rest = std.mem.trimLeft(u8, rest[cut..], " ");
        at += rh;
    }
}

pub const Geo = struct { x0: i32, cw: i32, rh: i32, fh: i32, gap: i32 };
