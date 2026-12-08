const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const app = @import("../settings.zig");
const picture_file = @import("../zdos/picture.zig");
const filedialog = @import("../zdos/filedialog.zig");
const colordialog = @import("../zdos/colordialog.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const uikit = @import("../zdos/ui.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const Widget = uikit.Widget;
const a = app.a;
const common = @import("common.zig");
const Geo = common.Geo;
const Page = common.Page;
const State = common.State;
const add = common.add;
const addText = common.addText;
const button = common.button;
const field = common.field;
const paint = @import("pages.zig").paint;
const radio = common.radio;
const setNote = common.setNote;
const swatches = common.swatches;

// WALLPAPER: the theme's background, a color or a picture

pub fn colorText(buf: []u8, c: u32) []const u8 {
    return std.fmt.bufPrint(buf, "#{X:0>6}", .{c}) catch "";
}

pub fn build(st: *State) void {
    const cfg = app.config;
    for ([_][]const u8{ "The theme's", "Color", "Picture" }, 0..) |name, i| {
        st.walls[i] = radio(st, 4, name, @intFromEnum(cfg.wallpaper) == i);
    }
    var b: [16]u8 = undefined;
    st.color = field(st, colorText(&b, cfg.wall_color orelse app.t.background));
    var w: Widget = .{ .kind = .button, .flat = true };
    // the colour drawn in it (draw); its name a tooltip:
    w.tip = "Choose a color";
    st.pick = add(st, w);
    for (&st.swatch) |*sw| sw.* = add(st, .{ .kind = .button, .flat = true });
    st.picture = field(st, cfg.picture());
    st.browse = button(st, "...", false);
    st.fit = add(st, .{ .kind = .dropdown, .items = &fit_names, .sel = @intFromEnum(cfg.fit) });
}

pub const fit_names = [_][]const u8{ "Fill", "Stretch", "Tile", "Center" };

pub fn pickWall(st: *State, k: usize) void {
    for (st.walls, 0..) |ri, i| st.get(ri).checked = i == k;
}

pub fn chosenWall(st: *State) app.config.Wallpaper {
    for (st.walls, 0..) |ri, i| {
        if (st.get(ri).checked) return @enumFromInt(i);
    }
    return .theme;
}

pub fn chosenFit(st: *State) app.config.Fit {
    return @enumFromInt(st.get(st.fit).sel orelse 0);
}

pub fn chosenColor(st: *State) ?u32 {
    return app.config.parseColor(std.mem.trim(u8, st.text(st.color), " "));
}

pub fn picturePath(st: *State) []const u8 {
    return std.mem.trim(u8, st.text(st.picture), " \"");
}

// The choosers' answers
pub fn colorChosen(c: u32) void {
    const st = common.state orelse return;
    var b: [16]u8 = undefined;
    st.get(st.color).set(colorText(&b, c));
    pickWall(st, 1);
    st.dirty[@intFromEnum(Page.wallpaper)] = true;
    paint(st);
}

pub fn pictureChosen(path: []const u8) void {
    const st = common.state orelse return;
    st.get(st.picture).set(path);
    pickWall(st, 2);
    st.dirty[@intFromEnum(Page.wallpaper)] = true;
    paint(st);
}

pub fn applyWallpaper(st: *State) void {
    const cfg = app.config;
    const mode = chosenWall(st);
    const c = chosenColor(st);
    if (c == null and mode == .color) return setNote(st, true, "The color is #RRGGBB, as #1F3A5F", .{});
    if (c) |v| cfg.wall_color = v;
    const path = picturePath(st);
    if (mode == .picture) {
        if (path.len == 0) return setNote(st, true, "No picture chosen", .{});
        if (!looksLikePicture(path)) return setNote(st, true, "{s}: not a picture ZDOS reads (PNG, JPEG, BMP)", .{std.fs.path.basenameWindows(path)});
        if (!isFile(path)) return setNote(st, true, "No such picture: {s}", .{path});
    }
    cfg.setPicture(path);
    cfg.fit = chosenFit(st);
    cfg.wallpaper = mode;
    // EXPLORER shows it (and says when the picture can't be read):
    if (cfg.save()) |err| setNote(st, true, "{s}", .{err});
}

// THE PREVIEW: the desktop small, the screen's shape; the picture
// read once for it, made again when the fit or the color changes
pub const preview = struct {
    var src: ?gdi.Surface = null;
    var src_path: [300]u8 = undefined;
    var src_len: usize = 0;
    var src_bad = false;
    var made: ?gdi.Surface = null;
    var made_key: struct { fit: app.config.Fit = .fill, back: u32 = 0, w: i32 = 0, h: i32 = 0, gen: u32 = 0 } = .{};
    var gen: u32 = 0; // bumped with a new src

    pub fn drop() void {
        if (src) |*m| m.free(a);
        if (made) |*m| m.free(a);
        src = null;
        made = null;
        src_len = 0;
        src_bad = false;
    }

    pub fn picture(path: []const u8, fit: app.config.Fit, back: u32, w: i32, h: i32) ?*gdi.Surface {
        if (!std.mem.eql(u8, path, src_path[0..src_len])) {
            drop();
            src_len = @min(path.len, src_path.len);
            @memcpy(src_path[0..src_len], path[0..src_len]);
            src = picture_file.load(path);
            src_bad = src == null;
            gen +%= 1;
        }
        const s = &(src orelse return null);
        const key: @TypeOf(made_key) = .{ .fit = fit, .back = back, .w = w, .h = h, .gen = gen };
        if (made == null or !std.meta.eql(made_key, key)) {
            if (made) |*m| m.free(a);
            const k = @as(f32, @floatFromInt(w)) / @as(f32, @floatFromInt(@max(1, app.info.width)));
            made = picture_file.render(s, fit, w, h, back, k);
            made_key = key;
        }
        return if (made) |*m| m else null;
    }
};

// A name the wallpaper can be (picture.zig's kinds)
fn looksLikePicture(path: []const u8) bool {
    for ([_][]const u8{ ".png", ".jpg", ".jpeg", ".bmp" }) |x| {
        if (std.ascii.endsWithIgnoreCase(path, x)) return true;
    }
    return false;
}

fn isFile(path: []const u8) bool {
    const info = zdos.stat(path) catch return false;
    return !info.is_dir;
}

// The preview's picture: only a name that is one and a file that is
// there (not each half-typed name), else none
fn readable(path: []const u8) bool {
    return path.len > 0 and looksLikePicture(path) and isFile(path);
}

pub fn drawPreview(st: *State, c: *gdi.Canvas) void {
    const t = app.t;
    const r = st.preview;
    const back = chosenColor(st) orelse app.t.background;
    switch (chosenWall(st)) {
        .theme => c.fill(r, t.background),
        .color => c.fill(r, back),
        .picture => {
            const path = picturePath(st);
            if (!readable(path)) preview.drop();
            const m = if (readable(path)) preview.picture(path, chosenFit(st), back, r.width(), r.height()) else null;
            if (m) |p| c.copy(p, 0, 0, r) else c.fill(r, t.background);
        },
    }
    c.frame(r.inset(-app.s.line(1)), app.s.line(1), t.border);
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
    // the preview on the right, the screen's shape:
    const pw = s.px(176);
    const ph = @max(s.px(40), @divFloor(pw * @max(1, app.info.height), @max(1, app.info.width)));
    st.preview = Rect.xywh(x0 + cw - pw, y + rh, pw, ph);
    const lw = cw - pw - s.px(16); // the controls' width
    addText(st, p, Rect.xywh(x0, y, lw, rh), "Background", .bold);
    addText(st, p, Rect.xywh(st.preview.left, y, pw, rh), "Preview", .dim);
    y += rh;
    // one under another, left of the preview:
    for (st.walls) |ri| {
        st.get(ri).rect = Rect.xywh(x0, y, lw, rh);
        y += rh;
    }
    y += gap;
    addText(st, p, Rect.xywh(x0, y, lw, rh), "Color", .bold);
    y += rh;
    st.get(st.color).rect = Rect.xywh(x0, y, s.px(100), fh);
    st.get(st.pick).rect = Rect.xywh(x0 + s.px(108), y, fh + s.px(8), fh);
    y += fh + s.px(6);
    var x = x0;
    for (st.swatch[0..]) |wi| {
        st.get(wi).rect = Rect.xywh(x, y, fh, fh);
        x += fh + s.px(6);
    }
    y += fh + gap;
    addText(st, p, Rect.xywh(x0, y, lw, rh), "Picture", .bold);
    y += rh;
    const dots = s.px(40);
    st.get(st.picture).rect = Rect.xywh(x0, y, lw - dots - s.px(6), fh);
    st.get(st.browse).rect = Rect.xywh(x0 + lw - dots, y, dots, fh);
    y += fh + s.px(6);
    addText(st, p, Rect.xywh(x0, y, s.px(40), fh), "Fit", .plain);
    st.get(st.fit).rect = Rect.xywh(x0 + s.px(44), y, s.px(120), fh);
    y += fh;
    y = @max(y, st.preview.bottom);
    return y - y0;
}

// A WIDGET OF THE PAGE CHANGED: what follows from it
pub fn react(st: *State, i: usize) void {
    for (st.swatch[0..], swatches) |wi, col| {
        if (wi != i) continue;
        var b: [16]u8 = undefined;
        st.get(st.color).set(colorText(&b, col));
        pickWall(st, 1);
    }
    if (i == st.color) pickWall(st, 1);
    if (i == st.picture) pickWall(st, 2);
    if (i == st.pick) colordialog.open(app.host(), "Colour", chosenColor(st) orelse app.t.background, &colorChosen);
    if (i == st.browse) filedialog.open(app.host(), .{ .title = "Choose a picture", .filters = &.{ .{ .label = "Pictures", .exts = "PNG,JPG,JPEG,BMP" }, .{ .label = "All files" } }, .start = picturePath(st) }, &pictureChosen);
}

// A color button's focus (after Tab): around it, the color
// covering the kit's ring inside
fn focusRing(st: *State, pc: *gdi.Canvas, wi: usize) void {
    if (st.ui.focus != wi or !st.ui.cues) return;
    const s = app.s;
    pc.frameRound(st.get(wi).rect, @floatFromInt(s.px(Theme.radius)), @floatFromInt(s.line(1)), app.t.focus);
}

// The colors on their flat buttons, the preview
pub fn draw(st: *State, pc: *gdi.Canvas, dim: *gdi.Font) void {
    const t = app.t;
    const s = app.s;
    const rad: f32 = @floatFromInt(s.px(Theme.radius));
    const cr = st.get(st.pick).rect.inset(s.px(3));
    if (chosenColor(st)) |col| pc.fillRound(cr, rad, col);
    pc.frameRound(cr, rad, @floatFromInt(s.line(1)), if (st.get(st.pick).hot) t.focus else t.border);
    focusRing(st, pc, st.pick);
    for (st.swatch[0..], swatches) |wi, col| {
        const r = st.get(wi).rect.inset(s.px(2));
        pc.fillRound(r, rad, col);
        pc.frameRound(r, rad, @floatFromInt(s.line(1)), if (st.get(wi).hot) t.focus else t.border);
        focusRing(st, pc, wi);
    }
    drawPreview(st, pc);
    if (chosenWall(st) == .picture and preview.src_bad and picturePath(st).len > 0) {
        st.ui.textMid(pc, dim, Rect.xywh(st.preview.left, st.preview.bottom + s.px(4), st.preview.width(), s.px(Theme.row_height)), st.preview.left, "Cannot read it", t.error_);
    }
}
