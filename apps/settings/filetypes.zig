const std = @import("std");
const app = @import("../settings.zig");
const filedialog = @import("../zdos/filedialog.zig");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const assoc = zdos.assoc;

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const a = app.a;
const common = @import("common.zig");
const Geo = common.Geo;
const Page = common.Page;
const State = common.State;
const TypeRow = common.TypeRow;
const addText = common.addText;
const add_ext = common.add_ext;
const add_proto = common.add_proto;
const button = common.button;
const field = common.field;
const layout = @import("pages.zig").layout;
const max_types = common.max_types;
const paint = @import("pages.zig").paint;
const setNote = common.setNote;

// FILE TYPES: the registry's extensions and protocols (the user's
// over every user's), each with its program, Change and Remove;
// new ones added; all written on Apply (assoc.zig)

pub fn listTypes(st: *State, list: []assoc.Entry) void {
    for ([_]bool{ false, true }) |protocols| {
        const n = assoc.list(list[0 .. max_types - st.type_count], protocols);
        std.mem.sort(assoc.Entry, list[0..n], {}, struct {
            pub fn lt(_: void, x: assoc.Entry, y: assoc.Entry) bool {
                return std.mem.lessThan(u8, x.label(), y.label());
            }
        }.lt);
        for (list[0..n]) |e| {
            const r = &st.types[st.type_count];
            r.* = .{ .entry = e, .protocol = protocols, .used = true, .listed = true };
            describe(r);
            st.type_count += 1;
        }
    }
}

pub fn build(st: *State) void {
    // on the heap, not the stack (large):
    if (a.alloc(assoc.Entry, max_types)) |list| {
        defer a.free(list);
        listTypes(st, list);
    } else |_| {}
    // the rest for new ones:
    for (st.type_count..max_types) |i| st.types[i] = .{};
    for (&st.types) |*r| {
        r.change = button(st, "Change...", false);
        r.remove = button(st, "Remove", false);
    }
    st.add_ext = field(st, "");
    st.add_ext_go = button(st, "Program...", false);
    st.add_proto = field(st, "");
    st.add_proto_go = button(st, "Program...", false);
    rowStates(st);
}

// The row's program and second line
pub fn describe(r: *TypeRow) void {
    const e = &r.entry;
    const p = assoc.programOf(e.cmd(), &r.program);
    r.program_len = p.len;
    var b: [400]u8 = undefined;
    const d = std.fmt.bufPrint(&b, "{s}", .{if (p.len > 0) p else e.cmd()}) catch "";
    r.detail_len = d.len;
    @memcpy(r.detail[0..d.len], d);
}

// Every user's entry isn't the user's to remove
pub fn rowStates(st: *State) void {
    for (&st.types) |*r| st.get(r.remove).enabled = r.used and !(r.entry.machine and r.state == .same);
}

// "txt", ".TXT", "https:", "https://": the bare name in lower case;
// null if it isn't one
pub fn typeName(text: []const u8, buf: *[32]u8) ?[]const u8 {
    var t = std.mem.trim(u8, text, " ");
    t = std.mem.trimLeft(u8, t, ".*");
    t = std.mem.trimRight(u8, t, ":/");
    if (t.len == 0 or t.len > buf.len) return null;
    for (t) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '+' and c != '-' and c != '_' and c != '.') return null;
    }
    return std.ascii.lowerString(buf[0..t.len], t);
}

pub fn chooseProgram(st: *State, row: usize) void {
    st.choosing = row;
    var b: [16]u8 = undefined;
    const apps = std.fmt.bufPrint(&b, "{c}:\\APPS", .{app.drive}) catch "";
    filedialog.open(app.host(), .{ .title = "Choose a program", .filters = &.{.{ .label = "Programs", .exts = "APP,EXE" }}, .start = apps }, &programChosen);
}

pub fn programChosen(path: []const u8) void {
    const st = common.state orelse return;
    var row = st.choosing;
    if (row == add_ext or row == add_proto) {
        const protocol = row == add_proto;
        const fi = if (protocol) st.add_proto else st.add_ext;
        var nb: [32]u8 = undefined;
        const name = typeName(st.text(fi), &nb) orelse {
            setNote(st, true, "Type {s} first", .{if (protocol) "a scheme, as https" else "an extension, as txt"});
            return paint(st);
        };
        // the same one again: that row:
        row = for (st.types[0..max_types], 0..) |*r, i| {
            if (r.used and r.protocol == protocol and std.mem.eql(u8, r.entry.label(), name)) break i;
        } else for (st.types[0..max_types], 0..) |*r, i| {
            if (!r.used) break i;
        } else return setNote(st, true, "No room for more", .{});
        const r = &st.types[row];
        if (!r.used) {
            const change = r.change;
            const remove = r.remove;
            r.* = .{ .protocol = protocol, .used = true, .change = change, .remove = remove };
            r.entry.name_len = name.len;
            @memcpy(r.entry.name[0..name.len], name);
        }
        st.get(fi).set("");
    }
    if (row >= max_types) return;
    const r = &st.types[row];
    const cmd = std.fmt.bufPrint(&r.entry.command, "\"{s}\" \"%1\"", .{path}) catch return;
    r.entry.command_len = cmd.len;
    // ours from now on, the user's own class:
    r.entry.foreign = false;
    r.entry.machine = false;
    r.state = .changed;
    describe(r);
    rowStates(st);
    st.dirty[@intFromEnum(Page.filetypes)] = true;
    layout(st);
    paint(st);
}

pub fn applyFileTypes(st: *State) void {
    var failed: usize = 0;
    for (&st.types) |*r| {
        if (!r.used) continue;
        const name = r.entry.label();
        switch (r.state) {
            .same => {},
            .changed => {
                const ok = if (r.protocol) assoc.setProtocol(name, r.entry.cmd()) else assoc.setExtension(name, r.entry.cmd());
                if (ok) r.listed = true else failed += 1;
                r.state = .same;
            },
            .removed => {
                if (r.protocol) assoc.removeProtocol(name) else assoc.removeExtension(name);
                r.used = false;
                r.listed = false;
                r.state = .same;
            },
        }
        describe(r);
    }
    rowStates(st);
    if (failed > 0) setNote(st, true, "Cannot save {d} of the file types", .{failed});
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
    // rows not shown: no room taken, nothing to click:
    for (&st.types) |*r| {
        st.get(r.change).rect = .{};
        st.get(r.remove).rect = .{};
    }
    for ([_]bool{ false, true }) |protocols| {
        addText(st, p, Rect.xywh(x0, y, cw, rh), if (protocols) "Protocols" else "Extensions", .bold);
        y += rh;
        const bw = s.px(84);
        const bx = x0 + cw - 2 * bw - s.px(8);
        const by = @divFloor(rh - s.px(Theme.button_height), 2);
        for (&st.types) |*r| {
            if (!r.used or r.protocol != protocols or r.state == .removed) continue;
            addText(st, p, Rect.xywh(x0, y, s.px(80), rh), r.entry.label(), .plain);
            addText(st, p, Rect.xywh(x0 + s.px(88), y, bx - x0 - s.px(96), rh), r.programName(), .plain);
            st.get(r.change).rect = Rect.xywh(bx, y + by, bw, s.px(Theme.button_height));
            st.get(r.remove).rect = Rect.xywh(bx + bw + s.px(8), y + by, bw, s.px(Theme.button_height));
            y += rh;
            addText(st, p, Rect.xywh(x0 + s.px(88), y, cw - s.px(88), rh), r.detail[0..r.detail_len], .dim);
            y += rh + s.px(4);
        }
        // the new one's row:
        const fi = if (protocols) st.add_proto else st.add_ext;
        const gi = if (protocols) st.add_proto_go else st.add_ext_go;
        st.get(fi).rect = Rect.xywh(x0, y, s.px(110), fh);
        st.get(gi).rect = Rect.xywh(x0 + s.px(118), y, s.px(120), fh);
        addText(st, p, Rect.xywh(x0 + s.px(250), y, cw - s.px(250), fh), if (protocols) "New, as https" else "New, as txt", .dim);
        y += fh + gap;
    }
    return y - y0;
}

// A WIDGET OF THE PAGE CHANGED: what follows from it
pub fn react(st: *State, i: usize) void {
    if (i == st.add_ext_go) chooseProgram(st, add_ext);
    if (i == st.add_proto_go) chooseProgram(st, add_proto);
    for (&st.types, 0..) |*r, k| {
        if (i == r.change) chooseProgram(st, k);
        if (i == r.remove) {
            // a new one, not yet written: gone at once:
            if (!r.listed) {
                r.used = false;
                r.state = .same;
            } else r.state = .removed;
            layout(st);
        }
    }
}
