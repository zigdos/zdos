const std = @import("std");
const app = @import("../settings.zig");
const zdos = @import("../zdos/zdos.zig");
const sys = @import("../zdos/system.zig");
const filedialog = @import("../zdos/filedialog.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const p9 = @import("../p9client/client.zig");
const wire = @import("../p9srv/wire.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const common = @import("common.zig");
const Edits = common.Edits;
const Geo = common.Geo;
const Page = common.Page;
const State = common.State;
const addText = common.addText;
const adminOnly = common.adminOnly;
const button = common.button;
const cfgValue = common.cfgValue;
const check = common.check;
const field = common.field;
const layout = @import("pages.zig").layout;
const none = common.none;
const paint = @import("pages.zig").paint;
const setNote = common.setNote;

// FILE SHARING: this computer's folders (READ= and WRITE= in P9.CFG,
// served by P9SRV) and network drives (DRIVES=); the keys in P9.KEY

const Own = struct { used: bool = false, folder: usize = none, name: usize = none, write: usize = none, remove: usize = none };
const Other = struct {
    text: [140]u8 = undefined, // HOST[:PORT][/FOLDER]
    len: usize = 0, // 0: free
    letter: usize = none,
    remove: usize = none,

    fn label(o: *const Other) []const u8 {
        return o.text[0..o.len];
    }
};

pub const Sharing = struct {
    own: [8]Own = @splat(.{}),
    others: [16]Other = @splat(.{}), // as many as P9.SYS takes
    add: usize = none,
    key: usize = none,
    no_key: usize = none,
    host: usize = none,
    host_key: usize = none,
    find: usize = none,
    keys: [4096]u8 = undefined, // P9.KEY
    keys_len: usize = 0,
    keys_changed: bool = false,
    own_changed: bool = false,
    others_changed: bool = false,
};

const default_port = 5640;

fn keyPath(buf: []u8) []const u8 {
    return std.fmt.bufPrint(buf, "{c}:\\CONF\\P9.KEY", .{app.drive}) catch "";
}

fn cfgPath(buf: []u8) []const u8 {
    return std.fmt.bufPrint(buf, "{c}:\\CONF\\P9.CFG", .{app.drive}) catch "";
}

pub fn build(st: *State) void {
    const h = &st.sharing;
    for (&h.own) |*o| {
        o.folder = field(st, "");
        o.name = field(st, "");
        o.write = check(st, "Can write", false);
        o.remove = button(st, "Remove", false);
    }
    h.add = button(st, "Add folder...", false);
    h.no_key = check(st, "No key: anyone in the network gets in", false);
    h.key = field(st, "");
    for (&h.others) |*o| {
        o.letter = field(st, "");
        o.remove = button(st, "Remove", false);
    }
    h.host = field(st, "");
    h.host_key = field(st, "");
    h.find = button(st, "Find", false);

    var pb: [40]u8 = undefined;
    const text = app.readFile(cfgPath(&pb), &common.cfg_buf) orelse "";
    for ([_][]const u8{ "READ", "WRITE" }) |name| {
        var it = std.mem.tokenizeScalar(u8, cfgValue(text, name) orelse "", ',');
        while (it.next()) |x| {
            const eq = std.mem.indexOfScalar(u8, x, '=') orelse continue;
            _ = addOwn(st, std.mem.trim(u8, x[eq + 1 ..], " \t"), std.mem.trim(u8, x[0..eq], " \t"), name.len == 5);
        }
    }
    var it = std.mem.tokenizeAny(u8, cfgValue(text, "DRIVES") orelse "", ", \t");
    while (it.next()) |x| {
        const assigned = x.len > 2 and x[1] == '=';
        const o = addOther(st, if (assigned) x[2..] else x) orelse continue;
        if (assigned) st.get(o.letter).set(x[0..1]);
    }
    st.get(h.no_key).checked = std.ascii.eqlIgnoreCase(cfgValue(text, "NO_KEY") orelse "", "true");
    if (app.readFile(keyPath(&pb), &h.keys)) |k| h.keys_len = k.len;
    st.get(h.key).set(wire.keyFor(h.keys[0..h.keys_len], ""));
}

fn addOwn(st: *State, folder: []const u8, name: []const u8, write: bool) bool {
    for (&st.sharing.own) |*o| {
        if (o.used) continue;
        o.used = true;
        st.get(o.folder).set(folder);
        st.get(o.name).set(name);
        st.get(o.write).checked = write;
        return true;
    }
    return false;
}

fn addOther(st: *State, text: []const u8) ?*Other {
    const h = &st.sharing;
    if (text.len == 0 or text.len > h.others[0].text.len) return null;
    for (&h.others) |*o| if (std.ascii.eqlIgnoreCase(o.label(), text)) return o;
    for (&h.others) |*o| if (o.len == 0) {
        @memcpy(o.text[0..text.len], text);
        o.len = text.len;
        st.get(o.letter).set("");
        return o;
    };
    return null;
}

fn folderChosen(path: []const u8) void {
    const st = common.state orelse return;
    const h = &st.sharing;
    const base = std.fs.path.basenameWindows(path);
    if (!addOwn(st, path, if (base.len > 0) base else path[0..1], false)) {
        setNote(st, true, "No room for more folders", .{});
        return paint(st);
    }
    h.own_changed = true;
    // A key from the start:
    if (st.text(h.key).len == 0 and !st.get(h.no_key).checked) {
        var b: [16]u8 = undefined;
        zdos.randomBytes(&b);
        st.get(h.key).set(&std.fmt.bytesToHex(b, .lower));
        h.keys_changed = true;
    }
    st.dirty[@intFromEnum(Page.sharing)] = true;
    layout(st);
    paint(st);
}

// The folders of a server, all added
fn ask(st: *State) void {
    const h = &st.sharing;
    const text = std.mem.trim(u8, st.text(h.host), " ");
    const at = text[0 .. std.mem.indexOfScalar(u8, text, '/') orelse text.len];
    const colon = std.mem.indexOfScalar(u8, at, ':');
    const host = at[0 .. colon orelse at.len];
    if (host.len == 0) return setNote(st, true, "Type the address of a computer first", .{});
    const port = if (colon) |c| std.fmt.parseInt(u16, at[c + 1 ..], 10) catch return setNote(st, true, "{s} is not a port", .{at[c + 1 ..]}) else default_port;
    const typed = std.mem.trim(u8, st.text(h.host_key), " ");
    const Found = struct {
        st: *State,
        at: []const u8,
        count: usize = 0,
        full: bool = false,

        fn each(f: *@This(), name: []const u8) void {
            var b: [140]u8 = undefined;
            f.count += 1;
            // DRIVES= has no quotes:
            const line = std.fmt.bufPrint(&b, "{s}/{s}", .{ f.at, name }) catch "";
            if (std.mem.indexOfAny(u8, name, ", \t") != null or addOther(f.st, line) == null) f.full = true;
        }
    };
    var found: Found = .{ .st = st, .at = at };
    const opened = p9.Client.open(zdos.allocator, host, port, typed) catch |err| again: {
        // No key typed: the known one:
        const known = wire.keyFor(h.keys[0..h.keys_len], host);
        break :again if (err == error.NeedsKey and known.len > 0) p9.Client.open(zdos.allocator, host, port, known) else err;
    };
    const c = opened catch |err| {
        if (err != error.NotP9srv) return setNote(st, true, "{s}: {s}", .{ at, p9.errorText(err) });
        // Other 9P servers don't tell their folders:
        if (std.mem.indexOfAny(u8, text, ", \t") != null or addOther(st, text) == null) return setNote(st, true, "{s} could not be added", .{text});
        h.others_changed = true;
        return setNote(st, false, "{s} added", .{text});
    };
    defer c.close();
    for (c.shares.items) |*x| found.each(x.name());
    if (typed.len > 0) setKey(h, host, typed);
    if (found.count > 0) h.others_changed = true;
    st.get(h.host_key).set("");
    if (found.full) return setNote(st, true, "Not all folders of {s} could be added", .{at});
    setNote(st, false, "{s}: {d} folder{s}", .{ at, found.count, if (found.count == 1) "" else "s" });
}

// The line of host in P9.KEY ("": this computer's)
fn setKey(h: *Sharing, host: []const u8, key: []const u8) void {
    const old = h.keys[0..h.keys_len];
    var out: [h.keys.len]u8 = undefined;
    var w = std.io.fixedBufferStream(&out);
    if (key.len > 0) w.writer().print("{s}{s}{s}\n", .{ host, if (host.len > 0) "=" else "", key }) catch return;
    var it = std.mem.tokenizeAny(u8, old, "\r\n");
    while (it.next()) |line| {
        if (std.ascii.eqlIgnoreCase(wire.keyHost(std.mem.trim(u8, line, " \t")), host)) continue;
        w.writer().print("{s}\n", .{line}) catch return;
    }
    h.keys_len = w.getWritten().len;
    @memcpy(h.keys[0..h.keys_len], w.getWritten());
    h.keys_changed = true;
}

// P9.CFG written; false: a value is wrong (and said)
pub fn save(st: *State) bool {
    var e: Edits = .{};
    const h = &st.sharing;
    var lists: [2]std.BoundedArray(u8, 900) = .{ .{}, .{} };
    var any = false;
    for (&h.own) |*o| {
        if (!o.used) continue;
        any = true;
        const folder = std.mem.trim(u8, st.text(o.folder), " ");
        const name = std.mem.trim(u8, st.text(o.name), " ");
        const there = if (zdos.stat(folder)) |x| x.is_dir else |_| false;
        if (!there and !isRoot(folder)) return wrong(st, "No such folder: {s}", folder);
        if (name.len == 0 or name.len > 64 or std.mem.indexOfAny(u8, name, ",=/\\:#") != null) return wrong(st, "Not a name to share by: {s}", name);
        if (std.mem.indexOfAny(u8, folder, ",#") != null) return wrong(st, "A shared folder can't have , or # in its name: {s}", folder);
        for (&h.own) |*x| {
            if (x != o and x.used and std.ascii.eqlIgnoreCase(std.mem.trim(u8, st.text(x.name), " "), name)) return wrong(st, "Two folders are shared as {s}", name);
        }
        const l = &lists[@intFromBool(st.get(o.write).checked)];
        l.writer().print("{s}{s}={s}", .{ if (l.len > 0) ", " else "", name, folder }) catch return wrong(st, "Too many long folders{s}", "");
    }
    const key = std.mem.trim(u8, st.text(h.key), " ");
    const no_key = st.get(h.no_key).checked;
    if (any and !no_key and key.len < wire.least_key) return wrong(st, "The key needs 8 characters or more{s}", "");
    if (wire.keyHost(key).len > 0) return wrong(st, "The key can't have = in it{s}", "");
    if (!std.mem.eql(u8, key, wire.keyFor(h.keys[0..h.keys_len], ""))) setKey(h, "", key);
    if (h.own_changed) {
        e.set("READ", if (lists[0].len > 0) lists[0].slice() else null);
        e.set("WRITE", if (lists[1].len > 0) lists[1].slice() else null);
        e.set("NO_KEY", if (no_key) "true" else "false");
    }
    if (h.others_changed) {
        var servers: std.BoundedArray(u8, 1000) = .{};
        for (&h.others) |*o| {
            if (o.len == 0) continue;
            const typed = std.mem.trim(u8, st.text(o.letter), " :");
            var lb: [1]u8 = undefined;
            const letter = if (typed.len == 1) std.ascii.upperString(&lb, typed) else typed;
            if (letter.len > 1 or letter.len == 1 and (letter[0] < 'D' or letter[0] > 'Z')) return wrong(st, "Not a drive letter from D to Z: {s}", letter);
            for (&h.others) |*x| {
                if (x != o and x.len > 0 and letter.len > 0 and std.ascii.eqlIgnoreCase(std.mem.trim(u8, st.text(x.letter), " :"), letter)) return wrong(st, "Two drives have the letter {s}", letter);
            }
            servers.writer().print("{s}{s}{s}{s}", .{ if (servers.len > 0) ", " else "", letter, if (letter.len > 0) "=" else "", o.label() }) catch return wrong(st, "Too many folders of other computers{s}", "");
        }
        e.set("DRIVES", if (servers.len > 0) servers.slice() else null);
    }
    if (e.count == 0) return true;
    var pb: [40]u8 = undefined;
    const path = cfgPath(&pb);
    common.writeEdits(path, &e) catch |err| {
        setNote(st, true, "Cannot save {s}: {s}", .{ path, zdos.message(err) });
        return false;
    };
    return true;
}

fn wrong(st: *State, comptime fmt: []const u8, what: []const u8) bool {
    setNote(st, true, fmt, .{what});
    return false;
}

fn isRoot(path: []const u8) bool {
    if (path.len != 3 or path[1] != ':' or path[2] != '\\') return false;
    const d = zdos.openDir(path) catch return false;
    d.close();
    return true;
}

// The keys, then the service and the drives with them
pub fn apply(st: *State) void {
    const h = &st.sharing;
    const restart = h.own_changed or h.keys_changed;
    if (h.keys_changed) saveKeys(h) catch |err| return setNote(st, true, "Cannot save P9.KEY: {s}", .{zdos.message(err)});
    if (restart) runService(st);
    if (h.others_changed or h.keys_changed) sys.updateNetworkDrives() catch |err| setNote(st, true, "Network drives: {s}", .{zdos.message(err)});
    h.keys_changed = false;
    h.own_changed = false;
    h.others_changed = false;
}

fn saveKeys(h: *Sharing) zdos.Error!void {
    var pb: [40]u8 = undefined;
    const path = keyPath(&pb);
    const f = try zdos.open(path, .write);
    // Before the keys are in it:
    zdos.setOwner(path, null, @import("../zdos/users.zig").admins_gid) catch {};
    zdos.setMode(path, 0o660) catch {};
    f.writeAll(h.keys[0..h.keys_len]) catch |err| {
        f.close();
        return err;
    };
    try f.closeChecked();
}

// On with folders to share, off without
fn runService(st: *State) void {
    const on = for (st.sharing.own) |o| {
        if (o.used) break true;
    } else false;
    for (st.services[0..st.service_count]) |*sv| {
        if (!std.ascii.eqlIgnoreCase(sv.label(), "P9SRV")) continue;
        st.get(sv.check).checked = on;
        @import("services.zig").applyServices(st);
    }
    if (st.note_bad) return;
    if (runs()) {
        sys.serviceStop("P9SRV") catch |err| return setNote(st, true, "P9SRV: {s}", .{zdos.message(err)});
        const from = zdos.millis();
        while (runs() and zdos.millis() - from < 3000) zdos.sleep(50);
    }
    if (on) sys.serviceStart("P9SRV") catch |err| setNote(st, true, "P9SRV: {s}", .{zdos.message(err)});
}

fn runs() bool {
    var i: u32 = 0;
    while (sys.serviceInfo(i)) |inf| : (i += 1) {
        if (std.ascii.eqlIgnoreCase(inf.name[0..inf.name_len], "P9SRV")) return inf.task != 0;
    }
    return false;
}

// THE PAGE'S PLACE: its widgets and texts from y0; its height
pub fn place(st: *State, p: Page, g: Geo, y0: i32) i32 {
    const s = app.s;
    const h = &st.sharing;
    const x0 = g.x0;
    const cw = g.cw;
    const rh = g.rh;
    const fh = g.fh;
    const bh = s.px(Theme.button_height);
    const bw = s.px(72);
    const gap = s.px(6);
    var y = adminOnly(st, p, x0, y0, cw, rh);
    addText(st, p, Rect.xywh(x0, y, cw, rh), "Shared from this machine [9P]", .bold);
    y += rh;
    const nw = s.px(92);
    const ww = s.px(92);
    const pw = cw - nw - ww - bw - 3 * gap;
    var shown = false;
    for (&h.own) |*o| shown = shown or o.used;
    if (shown) {
        addText(st, p, Rect.xywh(x0, y, pw, rh), "Folder", .dim);
        addText(st, p, Rect.xywh(x0 + pw + gap, y, nw, rh), "Name", .dim);
        y += rh;
    }
    for (&h.own) |*o| {
        for ([_]usize{ o.folder, o.name, o.write, o.remove }) |i| st.get(i).rect = .{};
        if (!o.used) continue;
        var x = x0;
        st.get(o.folder).rect = Rect.xywh(x, y, pw, fh);
        x += pw + gap;
        st.get(o.name).rect = Rect.xywh(x, y, nw, fh);
        x += nw + gap;
        st.get(o.write).rect = Rect.xywh(x, y, ww, fh);
        x += ww + gap;
        st.get(o.remove).rect = Rect.xywh(x, y + @divFloor(fh - bh, 2), bw, bh);
        y += fh + gap;
    }
    st.get(h.add).rect = Rect.xywh(x0, y, s.px(110), bh);
    y += bh + gap;
    st.get(h.no_key).rect = Rect.xywh(x0, y, cw, fh);
    y += fh;
    st.get(h.key).rect = .{};
    if (!st.get(h.no_key).checked) {
        addText(st, p, Rect.xywh(x0, y, cw, rh), "Key for other computers (8 characters or more)", .dim);
        y += rh;
        st.get(h.key).rect = Rect.xywh(x0, y, s.px(300), fh);
        y += fh;
    }
    y += g.gap;

    addText(st, p, Rect.xywh(x0, y, cw, rh), "Network drives [9P]", .bold);
    y += rh;
    const lw = s.px(44);
    for (&h.others) |*o| {
        if (o.len == 0) continue;
        addText(st, p, Rect.xywh(x0, y, cw, rh), "Letter (empty: the next free one)", .dim);
        y += rh;
        break;
    }
    for (&h.others) |*o| {
        st.get(o.letter).rect = .{};
        st.get(o.remove).rect = .{};
        if (o.len == 0) continue;
        st.get(o.letter).rect = Rect.xywh(x0, y, lw, fh);
        addText(st, p, Rect.xywh(x0 + lw + gap, y, cw - lw - bw - 2 * gap, fh), o.label(), .plain);
        st.get(o.remove).rect = Rect.xywh(x0 + cw - bw, y + @divFloor(fh - bh, 2), bw, bh);
        y += fh + s.px(2);
    }
    const hw = s.px(150);
    const kw = cw - hw - bw - 2 * gap;
    addText(st, p, Rect.xywh(x0, y, hw, rh), "Address", .dim);
    addText(st, p, Rect.xywh(x0 + hw + gap, y, kw, rh), "Its key (empty: none)", .dim);
    y += rh;
    st.get(h.host).rect = Rect.xywh(x0, y, hw, fh);
    st.get(h.host_key).rect = Rect.xywh(x0 + hw + gap, y, kw, fh);
    st.get(h.find).rect = Rect.xywh(x0 + cw - bw, y + @divFloor(fh - bh, 2), bw, bh);
    y += fh + g.gap;
    return y - y0;
}

// A WIDGET OF THE PAGE CHANGED: what follows from it
pub fn react(st: *State, i: usize) void {
    const h = &st.sharing;
    if (i == h.add) filedialog.open(app.host(), .{ .mode = .folder }, &folderChosen);
    if (i == h.no_key) {
        h.own_changed = true;
        layout(st);
    }
    if (i == h.find) {
        ask(st);
        layout(st);
    }
    for (&h.own) |*o| {
        if (i == o.folder or i == o.name or i == o.write or i == o.remove) h.own_changed = true;
        if (i != o.remove) continue;
        o.used = false;
        layout(st);
    }
    for (&h.others) |*o| {
        if (i == o.letter or i == o.remove) h.others_changed = true;
        if (i != o.remove) continue;
        o.len = 0;
        layout(st);
    }
}
