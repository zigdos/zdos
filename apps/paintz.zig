// PAINTZ [FILE]: pictures in layers. Brushes, shapes, fill,
// selections, filters, text and 3D layer effects; PSD (with kept)
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const gdi = @import("zdos/gdi/gdi.zig");
const zwin = @import("zdos/zwin.zig");
const uikit = @import("zdos/ui.zig");
const menubar = @import("zdos/menubar.zig");
const toolbar = @import("zdos/toolbar.zig");
const popup = @import("zdos/popup.zig");
const filedialog = @import("zdos/filedialog.zig");
const colordialog = @import("zdos/colordialog.zig");
const image = @import("paintz/image.zig");
const history = @import("paintz/history.zig");
const journal = @import("paintz/journal.zig");
const paint = @import("paintz/paint.zig");
const filters = @import("paintz/filters.zig");
const effects = @import("paintz/effects.zig");
const psd = @import("paintz/psd.zig");
const codecs = @import("paintz/codecs.zig");
const textlayer = @import("paintz/text.zig");
const form = @import("paintz/form.zig");
const transform = @import("paintz/transform.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 6, 1, 0 };
pub const zdos_program_flags = zdos.ProgramFlags{ .kind = .gui, .dpi = .aware };
pub const zdos_api_version: u32 = 2;

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const a = zdos.allocator;
const K = zwin.EventKind;
const M = zdos.Mod;

// THE STATE

var client: zwin.Client = undefined;
var fonts: gdi.Fonts = undefined;
var t: *const Theme = &gdi.dark;
var s: gdi.Scale = .{};
var info: zwin.Reply = .{};
var win: zwin.Window = undefined;
var ui: uikit.Ui = undefined;
var mb: menubar.MenuBar = .{};
var tb: toolbar.Bar = .{};
var quit = false;

var doc: *image.Doc = undefined;
var have_doc = false; // doc and hist set
var store: journal.FileStore = .{};
var hist: history.History = undefined;
var path_buf: [260]u8 = undefined;
var path_len: usize = 0;
var modified = false;
var note_buf: [160]u8 = undefined;
var note_len: usize = 0;

const Tool = enum { move, select_rect, select_ellipse, pencil, brush, airbrush, eraser, smudge, fill, gradient, picker, line, rect, ellipse, text };
const tool_names = [_][]const u8{ "Move (V)", "Rectangle select (M)", "Ellipse select (M)", "Pencil (P)", "Brush (B)", "Airbrush (A)", "Eraser (E)", "Smudge (S): the opacity is its strength", "Fill (G)", "Gradient (G): drag from the first color to the second", "Color picker (I)", "Line (L)", "Rectangle (R)", "Ellipse (O)", "Text (T)" };
var tool: Tool = .brush;
var primary: u32 = 0xFF000000;
var secondary: u32 = 0xFFFFFFFF;

// the view: picture pixels at the canvas's top left, screen pixels
// per picture pixel
var zoom: f32 = 1;
var vx: f32 = 0;
var vy: f32 = 0;
const zooms = [_]f32{ 0.125, 1.0 / 6.0, 0.25, 1.0 / 3.0, 0.5, 2.0 / 3.0, 1, 1.5, 2, 3, 4, 6, 8, 12, 16, 24, 32 };

// the window's parts, after layout
var canvas_r: Rect = .{};
var tools_r: Rect = .{};
var panel_r: Rect = .{};
var status_r: Rect = .{};
var hbar_r: Rect = .{};
var vbar_r: Rect = .{};
var colors_r: Rect = .{};
var primary_r: Rect = .{};
var secondary_r: Rect = .{};
var swap_r: Rect = .{};
var layers_r: Rect = .{};
var labels: [8]struct { r: Rect, text: []const u8 } = undefined;
var label_count: usize = 0;

// the panel's widgets
var w_size: usize = 0;
var w_hard: usize = 0;
var w_opacity: usize = 0;
var w_tol: usize = 0;
var w_filled: usize = 0;
var w_contig: usize = 0;
var w_radial: usize = 0;
var w_reset: usize = 0;
var w_lopacity: usize = 0;
var w_blend: usize = 0;
var layer_buttons: [6]usize = undefined;
const layer_button_names = [_][]const u8{ "New", "Copy", "Delete", "Up", "Down", "Merge" };

// a layer property being changed by the panel (one step when done)
var pending_props: ?struct { id: u32, was: history.Props } = null;

const Drag = union(enum) {
    none,
    stroke: struct { s: paint.Stroke, shape: ?paint.Shape, x0: f32, y0: f32 },
    move: struct { m: paint.Move, x0: i32, y0: i32, dx: i32 = 0, dy: i32 = 0 },
    select: struct { kind: image.Selection.Kind, x0: f32, y0: f32 },
    smudge: paint.Smudge,
    gradient: struct { x0: f32, y0: f32, x1: f32, y1: f32, c0: u32, c1: u32 },
    pan: struct { x: i32, y: i32, vx: f32, vy: f32 },
    hthumb: i32,
    vthumb: i32,
};
var drag: Drag = .none;
var mouse: [2]i32 = .{ -1, -1 };
var space_down = false;
var last_airbrush: u64 = 0;

pub fn main(args: []const u8) u8 {
    run(std.mem.trim(u8, args, " \t\r\n\"")) catch |err| {
        zdos.print("PAINTZ: ");
        zdos.print(@errorName(err));
        zdos.print("\n");
        return 1;
    };
    return 0;
}

fn run(arg: []const u8) !void {
    client = try zwin.Client.connect();
    defer client.disconnect();
    fonts = gdi.Fonts.init(a);
    info = try client.info();
    if (client.look()) |lk| {
        t = if (lk.light) &gdi.light else &gdi.dark;
        s = .{ .dpi = lk.dpi };
    } else |_| {}
    const ww = @min(s.px(1100), info.work.width() - s.px(40));
    const wh = @min(s.px(760), info.work.height() - s.px(60));
    win = try client.create("PaintZ", info.work.left + @divFloor(info.work.width() - ww, 2), info.work.top + @divFloor(info.work.height() - wh, 2), ww, wh, zwin.Flag.hidden);
    ui = .{ .fonts = &fonts, .t = t, .s = s, .clipboard = &client, .window = &win };
    buildPanel();
    tb.set(&toolbar_items);
    mb.menus = &menus;
    setupMenus();
    try newDoc(800, 600, false);
    if (arg.len > 0) openPath(arg);
    layout();
    fit();
    try client.show(&win, true);
    paintAll();
    // a picture of a session that ended without saving:
    if (journal.findOrphan()) |o| offerRecovery(o);
    while (!quit) {
        const now = zdos.millis();
        store.tick(now);
        filedialog.tick();
        form.tick(now);
        if (ui.tick(now)) paintAll();
        if (tb.tick(now)) paintAll();
        airbrushTick(now);
        tipTick(now);
        valueTick(now);
        const e = (client.waitEvent(if (drag == .stroke and tool == .airbrush) 50 else 250) catch break) orelse continue;
        dispatch(e);
        while (client.nextEvent()) |more| dispatch(more);
    }
    store.deinit();
}

// THE PICTURE

fn newDoc(w: i32, h: i32, transparent: bool) !void {
    const d = try image.Doc.init(a, w, h);
    errdefer d.deinit();
    const bg = try d.newLayer("Background");
    try d.insertLayer(0, bg);
    if (!transparent) {
        var st = paint.Stroke.begin(a, d, bg, null, "", 0xFFFFFFFF, 255);
        st.shape(.rect, 0, 0, @floatFromInt(w), @floatFromInt(h), 1, true, 1);
        st.finish();
    }
    setDoc(d, "");
}

// A picture to work on, its history started anew
fn setDoc(d: *image.Doc, path: []const u8) void {
    if (drag != .none) drag = .none;
    if (have_doc and doc != d) {
        hist.deinit();
        doc.deinit();
    }
    doc = d;
    have_doc = true;
    store.remove();
    if (!store.create()) note("No history file in TEMP: undo kept in memory, no crash recovery");
    hist = history.History.init(a, store.store(), d);
    path_len = @min(path.len, path_buf.len);
    @memcpy(path_buf[0..path_len], path[0..path_len]);
    modified = false;
    doc.current = doc.layers.items.len - 1;
    for (doc.layers.items) |l| if (l.text != null and l.tiles.len > 0) {
        var any = false;
        for (l.tiles) |tl| any = any or tl != null;
        if (!any) textlayer.render(doc, l, &fonts) catch {};
    };
    syncPanel();
    setTitle();
}

fn setTitle() void {
    var b: [300]u8 = undefined;
    const name = if (path_len > 0) std.fs.path.basenameWindows(path_buf[0..path_len]) else "Untitled";
    const title = std.fmt.bufPrint(&b, "{s}{s} - PaintZ", .{ name, if (modified) " *" else "" }) catch "PaintZ";
    client.setTitle(&win, title) catch {};
}

// Changes not saved: asked first
fn askQuit() void {
    if (!modified) {
        quit = true;
        return;
    }
    // Cancel the default: Enter keeps the picture:
    form.ask(host(), "Close PaintZ", &.{
        "The picture has changes not saved.",
        "Close without saving them?",
    }, "Close", struct {
        fn f(ok: bool, _: *const form.Form) void {
            if (ok) quit = true;
        }
    }.f);
}

fn changed() void {
    clampView();
    layersFollow();
    if (!modified) {
        modified = true;
        setTitle();
    }
    syncPanel();
}

fn note(text: []const u8) void {
    note_len = @min(text.len, note_buf.len);
    @memcpy(note_buf[0..note_len], text[0..note_len]);
}

fn updateEffects() void {
    for (doc.layers.items) |l| if (l.fx.any() and l.fx_dirty) {
        effects.update(a, doc, l);
        doc.dirtyAll();
    };
}

// FILES

fn readFile(path: []const u8) ?[]u8 {
    const f = zdos.open(path, .read) catch return null;
    defer f.close();
    const n = f.size() catch return null;
    const b = a.alloc(u8, @intCast(n)) catch return null;
    var got: usize = 0;
    while (got < b.len) {
        const k = f.read(b[got..]) catch break;
        if (k == 0) break;
        got += k;
    }
    return b[0..got];
}

// A picture file read (a note why not); psd: it was one
fn loadPicture(path: []const u8, psd_file: *bool) ?*image.Doc {
    const b = readFile(path) orelse {
        note("Can't read the file");
        return null;
    };
    defer a.free(b);
    const kind = codecs.kindOf(b);
    psd_file.* = kind == .psd;
    const d = switch (kind) {
        .png => codecs.readPng(a, b),
        .jpeg => codecs.readJpeg(a, b),
        .bmp => codecs.readBmp(a, b),
        .gif => codecs.readGif(a, b),
        .psd => blk: {
            const r = psd.read(a, b) catch {
                note("Only 8-bit RGB PSD files can be opened");
                return null;
            };
            if (r.flattened) note("Its layers use what PaintZ lacks: opened flattened");
            break :blk r.doc;
        },
        .unknown => {
            note("Not a picture PaintZ reads (PSD, PNG, JPEG, BMP, GIF)");
            return null;
        },
    } catch {
        note("A kind of that format PaintZ can't read");
        return null;
    };
    return d;
}

fn openPath(path: []const u8) void {
    var keep = false;
    const d = loadPicture(path, &keep) orelse return;
    // other formats saved again as PSD, not over themselves:
    setDoc(d, if (keep) path else "");
    if (!keep) {
        path_len = 0;
        setTitle();
    }
    layout();
    fit();
}

fn writeFile(path: []const u8, data: []const u8) bool {
    const f = zdos.open(path, .write) catch return false;
    defer f.close();
    f.writeAll(data) catch return false;
    return true;
}

// The picture's format by a file name's ending (null: PSD's)
fn exportFormat(path: []const u8) ?codecs.Format {
    const ends = [_]struct { []const u8, codecs.Format }{ .{ ".png", .png }, .{ ".jpg", .jpeg }, .{ ".jpeg", .jpeg }, .{ ".bmp", .bmp }, .{ ".gif", .gif } };
    for (ends) |e| if (std.ascii.endsWithIgnoreCase(path, e[0])) return e[1];
    return null;
}

// PSD: saved (its layers kept, the picture's file now); any other
// ending: exported, flattened
fn savePath(path: []const u8) void {
    store.flush();
    const fmt = exportFormat(path);
    const data = (if (fmt) |f| codecs.write(a, doc, f) else psd.write(a, doc)) catch return note("Not enough memory to save");
    defer a.free(data);
    if (!writeFile(path, data)) return note("Can't write the file");
    if (fmt == null) {
        path_len = @min(path.len, path_buf.len);
        @memcpy(path_buf[0..path_len], path[0..path_len]);
        modified = false;
    }
    note(if (fmt != null) "Exported" else "Saved");
    setTitle();
}

fn host() uikit.Host {
    return .{ .client = &client, .fonts = &fonts, .theme = t, .scale = s, .screen_w = info.width, .screen_h = info.height, .owner = win.id };
}

const pictures = [_]filedialog.Filter{ .{ .label = "Pictures", .exts = "PSD,PNG,JPG,JPEG,BMP,GIF" }, .{ .label = "All files" } };

const exports = [_]filedialog.Filter{
    .{ .label = "PNG", .exts = "PNG" },
    .{ .label = "JPEG", .exts = "JPG,JPEG" },
    .{ .label = "BMP", .exts = "BMP" },
    .{ .label = "GIF", .exts = "GIF" },
};

fn saveAs(png: bool) void {
    const opts: filedialog.Options = .{
        .title = if (png) "Export (PNG, JPEG, BMP, GIF)" else "Save as",
        .mode = .save,
        .filters = if (png) &exports else &.{.{ .label = "Photoshop (PSD)", .exts = "PSD" }},
        .start = path_buf[0..path_len],
        .name = if (png) "picture.png" else "picture.psd",
    };
    filedialog.open(host(), opts, if (png) exportChosen else saveChosen);
}

fn saveChosen(path: []const u8) void {
    var b: [264]u8 = undefined;
    const p = if (std.ascii.endsWithIgnoreCase(path, ".psd")) path else std.fmt.bufPrint(&b, "{s}.psd", .{path}) catch path;
    savePath(p);
    paintAll();
}

// The format by the name's ending; none: PNG
fn exportChosen(path: []const u8) void {
    var b: [264]u8 = undefined;
    const p = if (exportFormat(path) != null) path else std.fmt.bufPrint(&b, "{s}.png", .{path}) catch path;
    savePath(p);
    paintAll();
}

fn openChosen(path: []const u8) void {
    openPath(path);
    paintAll();
}

// DROPPED PICTURES: each a new layer, its middle where it fell (in
// the picture's middle when it fell outside the canvas)
fn dropped(e: zwin.Event) void {
    defer client.dragDone(win.id);
    const got = client.dragData(a) orelse return;
    defer a.free(got.data);
    if (got.format != zwin.Drop.files) return;
    var at = toDoc(e.x, e.y);
    if (!canvas_r.contains(e.x, e.y)) at = .{ @as(f32, @floatFromInt(doc.width)) / 2, @as(f32, @floatFromInt(doc.height)) / 2 };
    var lines = std.mem.tokenizeAny(u8, got.data, "\r\n");
    while (lines.next()) |p| {
        var was_psd = false;
        const src = loadPicture(p, &was_psd) orelse continue;
        defer src.deinit();
        const base = std.fs.path.basenameWindows(p);
        const name = base[0 .. std.mem.lastIndexOfScalar(u8, base, '.') orelse base.len];
        addPictureLayer(src, name, @as(i32, @intFromFloat(at[0])) - @divFloor(src.width, 2), @as(i32, @intFromFloat(at[1])) - @divFloor(src.height, 2));
    }
    paintAll();
}

// A picture as seen (its layers composed) in a new layer at x, y
fn addPictureLayer(src: *image.Doc, name: []const u8, x0: i32, y0: i32) void {
    for (src.layers.items) |l| if (l.fx.any()) effects.update(a, src, l);
    const l = doc.newLayer(name) catch return note("Not enough memory");
    var y = @max(0, -y0);
    while (y < src.height and y + y0 < doc.height) : (y += 1) {
        var x = @max(0, -x0);
        while (x < src.width and x + x0 < doc.width) : (x += 1) {
            const v = src.pixel(x, y);
            if (v >> 24 == 0) continue;
            const tl = doc.tileOf(l, @divFloor(x + x0, image.tile), @divFloor(y + y0, image.tile)) catch {
                doc.freeLayer(l);
                return note("Not enough memory");
            };
            tl[@intCast(@mod(y + y0, image.tile) * image.tile + @mod(x + x0, image.tile))] = v;
        }
    }
    const at = @min(doc.current + 1, doc.layers.items.len);
    doc.insertLayer(at, l) catch {
        doc.freeLayer(l);
        return note("No more layers");
    };
    hist.begin("Drop picture");
    hist.layerAdded(doc, at);
    hist.commit(doc);
    doc.current = at;
    changed();
}

// RECOVERY

var orphan: ?journal.Orphan = null;

fn offerRecovery(o: journal.Orphan) void {
    orphan = o;
    form.open(host(), "Recover", &.{
        .{ .kind = .note, .label = "PaintZ ended without saving a picture." },
        .{ .kind = .note, .label = "Recover it as it was at its last step?" },
    }, null, recoveryDone);
}

fn recoveryDone(ok: bool, _: *const form.Form) void {
    const o = orphan orelse return;
    orphan = null;
    defer zdos.delete(o.path()) catch {};
    if (!ok) return;
    var rs = journal.ReadStore.load(o.path()) orelse return note("The history can't be read");
    defer rs.free();
    const d = history.recover(a, rs.store()) catch return note("The history is damaged");
    setDoc(d, "");
    modified = true;
    setTitle();
    layout();
    fit();
    paintAll();
}

// MENUS

const Id = enum(u32) {
    new = 1,
    open,
    save,
    save_as,
    export_png,
    exit,
    undo,
    redo,
    cut,
    copy,
    paste,
    select_all,
    deselect,
    clear,
    fill_sel,
    layer_new,
    layer_copy,
    layer_delete,
    layer_up,
    layer_down,
    layer_merge,
    layer_props,
    layer_text,
    layer_fx,
    layer_rasterize,
    layer_flatten,
    layer_scale,
    layer_rotate,
    layer_flip_h,
    layer_flip_v,
    image_resize,
    image_crop,
    image_right,
    image_left,
    image_half,
    image_flip_h,
    image_flip_v,
    zoom_in,
    zoom_out,
    zoom_fit,
    zoom_actual,
    f_blur,
    f_pixelate,
    f_sharpen,
    f_brightness,
    f_hue,
    f_invert,
    f_grayscale,
    about,
};

fn id(i: Id) u32 {
    return @intFromEnum(i);
}

const menu_file = [_]popup.Item{
    .{ .label = "New...\tCtrl+N", .id = id(.new) },
    .{ .label = "Open...\tCtrl+O", .id = id(.open) },
    .{ .label = "Save\tCtrl+S", .id = id(.save) },
    .{ .label = "Save as...", .id = id(.save_as) },
    .{ .label = "Export...", .id = id(.export_png) },
    .{ .separator = true },
    .{ .label = "Exit", .id = id(.exit) },
};
const menu_edit = [_]popup.Item{
    .{ .label = "Undo\tCtrl+Z", .id = id(.undo) },
    .{ .label = "Redo\tCtrl+Y", .id = id(.redo) },
    .{ .separator = true },
    .{ .label = "Cut\tCtrl+X", .id = id(.cut) },
    .{ .label = "Copy\tCtrl+C", .id = id(.copy) },
    .{ .label = "Paste\tCtrl+V", .id = id(.paste) },
    .{ .separator = true },
    .{ .label = "Select all\tCtrl+A", .id = id(.select_all) },
    .{ .label = "Deselect\tCtrl+D", .id = id(.deselect) },
    .{ .label = "Clear\tDel", .id = id(.clear) },
    .{ .label = "Fill with color", .id = id(.fill_sel) },
};
const menu_layer = [_]popup.Item{
    .{ .label = "New layer\tCtrl+Shift+N", .id = id(.layer_new) },
    .{ .label = "Duplicate", .id = id(.layer_copy) },
    .{ .label = "Delete", .id = id(.layer_delete) },
    .{ .label = "Merge down", .id = id(.layer_merge) },
    .{ .label = "Flatten", .id = id(.layer_flatten) },
    .{ .separator = true },
    .{ .label = "Scale layer...", .id = id(.layer_scale) },
    .{ .label = "Rotate layer...", .id = id(.layer_rotate) },
    .{ .label = "Flip layer horizontally", .id = id(.layer_flip_h) },
    .{ .label = "Flip layer vertically", .id = id(.layer_flip_v) },
    .{ .separator = true },
    .{ .label = "Properties...", .id = id(.layer_props) },
    .{ .label = "Text...", .id = id(.layer_text) },
    .{ .label = "Effects...", .id = id(.layer_fx) },
    .{ .label = "Text to pixels", .id = id(.layer_rasterize) },
};
const menu_image = [_]popup.Item{
    .{ .label = "Resize...", .id = id(.image_resize) },
    .{ .label = "Crop to selection", .id = id(.image_crop) },
    .{ .separator = true },
    .{ .label = "Rotate 90 right", .id = id(.image_right) },
    .{ .label = "Rotate 90 left", .id = id(.image_left) },
    .{ .label = "Rotate 180", .id = id(.image_half) },
    .{ .label = "Flip horizontally", .id = id(.image_flip_h) },
    .{ .label = "Flip vertically", .id = id(.image_flip_v) },
};
const menu_filters = [_]popup.Item{
    .{ .label = "Blur...", .id = id(.f_blur) },
    .{ .label = "Pixelate...", .id = id(.f_pixelate) },
    .{ .label = "Sharpen...", .id = id(.f_sharpen) },
    .{ .separator = true },
    .{ .label = "Brightness and contrast...", .id = id(.f_brightness) },
    .{ .label = "Hue and saturation...", .id = id(.f_hue) },
    .{ .label = "Invert", .id = id(.f_invert) },
    .{ .label = "Grayscale", .id = id(.f_grayscale) },
};
const menu_view = [_]popup.Item{
    .{ .label = "Zoom in\tCtrl+=", .id = id(.zoom_in) },
    .{ .label = "Zoom out\tCtrl+-", .id = id(.zoom_out) },
    .{ .label = "Fit in window\tCtrl+0", .id = id(.zoom_fit) },
    .{ .label = "Actual size\tCtrl+1", .id = id(.zoom_actual) },
};
const menu_help = [_]popup.Item{.{ .label = "About PaintZ", .id = id(.about) }};
const menus = [_]menubar.Menu{
    .{ .label = "&File", .items = &menu_file },
    .{ .label = "&Edit", .items = &menu_edit },
    .{ .label = "&Image", .items = &menu_image },
    .{ .label = "&Layer", .items = &menu_layer },
    .{ .label = "Fil&ters", .items = &menu_filters },
    .{ .label = "&View", .items = &menu_view },
    .{ .label = "&Help", .items = &menu_help },
};

var toolbar_items = [_]toolbar.Item{
    .{ .id = id(.new), .icon = .new, .tip = "New" },
    .{ .id = id(.open), .icon = .open, .tip = "Open" },
    .{ .id = id(.save), .icon = .save, .tip = "Save" },
    .{ .kind = .separator },
    .{ .id = id(.undo), .icon = .undo, .tip = "Undo" },
    .{ .id = id(.redo), .icon = .redo, .tip = "Redo" },
    .{ .kind = .separator },
    .{ .id = id(.zoom_in), .icon = .zoom_in, .tip = "Zoom in" },
    .{ .id = id(.zoom_out), .icon = .zoom_out, .tip = "Zoom out" },
    .{ .id = id(.zoom_fit), .icon = .fit, .tip = "Fit in window" },
};

fn look() popup.Look {
    const f = ui.ui() orelse undefined;
    return .{ .client = &client, .theme = t, .scale = s, .font = f, .screen_w = info.width, .screen_h = info.height };
}

fn setupMenus() void {
    mb.setup(look(), &win, menuChosen);
}

fn menuChosen(chosen: u32) void {
    command(std.meta.intToEnum(Id, chosen) catch return);
    paintAll();
}

fn command(c: Id) void {
    switch (c) {
        .new => form.open(host(), "New picture", &.{
            .{ .kind = .spin, .label = "Width", .min = 1, .max = image.max_side, .value = doc.width },
            .{ .kind = .spin, .label = "Height", .min = 1, .max = image.max_side, .value = doc.height },
            .{ .kind = .check, .label = "Transparent background" },
        }, null, newChosen),
        .open => filedialog.open(host(), .{ .title = "Open", .filters = &pictures, .start = path_buf[0..path_len] }, openChosen),
        .save => if (path_len > 0) savePath(path_buf[0..path_len]) else saveAs(false),
        .save_as => saveAs(false),
        .export_png => saveAs(true),
        .exit => askQuit(),
        .undo => if (hist.undo(doc)) changed(),
        .redo => if (hist.redo(doc)) changed(),
        .cut => if (copySelection()) fillSelection(0, true),
        .copy => _ = copySelection(),
        .paste => paste(),
        .select_all => doc.selection = .{ .kind = .rect, .x0 = 0, .y0 = 0, .x1 = doc.width, .y1 = doc.height },
        .deselect => doc.selection = null,
        .clear => fillSelection(0, true),
        .fill_sel => fillSelection(primary, false),
        .layer_new => addLayer("Layer", null),
        .layer_copy => duplicateLayer(),
        .layer_delete => deleteLayer(),
        .layer_up => moveLayer(1),
        .layer_down => moveLayer(-1),
        .layer_merge => mergeDown(),
        .layer_props => propsDialog(),
        .layer_text => textDialog(null),
        .layer_fx => effectsDialog(),
        .layer_rasterize => if (doc.layer()) |l| if (l.text != null) {
            propsStep("Text to pixels", l, struct {
                fn f(x: *image.Layer) void {
                    x.text = null;
                }
            }.f);
        },
        .layer_flatten => flatten(),
        .layer_scale => xformDialog(.scale),
        .layer_rotate => xformDialog(.rotate),
        .layer_flip_h, .layer_flip_v => if (current()) |l| {
            const mid = layerCentre(l);
            const m: transform.Map = if (c == .layer_flip_h) .{ .a = -1, .c = 2 * mid[0], .smooth = false } else .{ .e = -1, .f = 2 * mid[1], .smooth = false };
            layerTransform(l, "Flip layer", m);
        },
        .image_resize => resizeDialog(),
        .image_crop => crop(),
        .image_right => turn(.right),
        .image_left => turn(.left),
        .image_half => turn(.half),
        .image_flip_h => turn(.flip_h),
        .image_flip_v => turn(.flip_v),
        .zoom_in => zoomStep(1, canvas_r.left + @divFloor(canvas_r.width(), 2), canvas_r.top + @divFloor(canvas_r.height(), 2)),
        .zoom_out => zoomStep(-1, canvas_r.left + @divFloor(canvas_r.width(), 2), canvas_r.top + @divFloor(canvas_r.height(), 2)),
        .zoom_fit => fit(),
        .zoom_actual => setZoom(1, canvas_r.left + @divFloor(canvas_r.width(), 2), canvas_r.top + @divFloor(canvas_r.height(), 2)),
        .f_blur => filterDialog(.blur),
        .f_pixelate => filterDialog(.pixelate),
        .f_sharpen => filterDialog(.sharpen),
        .f_brightness => filterDialog(.brightness),
        .f_hue => filterDialog(.hue),
        .f_invert => applyFilter(.invert, .{}),
        .f_grayscale => applyFilter(.grayscale, .{}),
        .about => form.message(host(), "About PaintZ", &.{
            "PaintZ 0.6.1",
            "Opens PSD, PNG, JPEG, BMP, GIF; saves PSD.",
            "Exports PNG, JPEG, BMP, GIF.",
        }),
    }
}

fn newChosen(ok: bool, f: *const form.Form) void {
    if (!ok) return;
    newDoc(f.value(0), f.value(1), f.value(2) != 0) catch return note("Not enough memory for that size");
    layout();
    fit();
    paintAll();
}

// LAYERS (each change a step of the history)

fn current() ?*image.Layer {
    return doc.layer();
}

fn addLayer(name: []const u8, txt: ?image.Text) void {
    const l = doc.newLayer(name) catch return note("Not enough memory");
    l.text = txt;
    const at = @min(doc.current + 1, doc.layers.items.len);
    doc.insertLayer(at, l) catch {
        doc.freeLayer(l);
        return note("No more layers");
    };
    if (txt != null) textlayer.render(doc, l, &fonts) catch {};
    hist.begin(if (txt != null) "Text" else "New layer");
    hist.layerAdded(doc, at);
    hist.commit(doc);
    doc.current = at;
    changed();
}

fn duplicateLayer() void {
    const src = current() orelse return;
    const l = doc.newLayer(src.name()) catch return;
    const keep = l.id;
    history.Props.of(src).apply(l);
    l.id = keep;
    for (src.tiles, 0..) |tl, i| if (tl) |p| {
        const c = a.create(image.Tile) catch continue;
        c.* = p.*;
        l.tiles[i] = c;
    };
    const at = doc.current + 1;
    doc.insertLayer(at, l) catch {
        doc.freeLayer(l);
        return;
    };
    hist.begin("Duplicate layer");
    hist.layerAdded(doc, at);
    hist.commit(doc);
    doc.current = at;
    changed();
}

fn deleteLayer() void {
    if (doc.layers.items.len <= 1) return note("A picture keeps one layer");
    const i = doc.current;
    hist.begin("Delete layer");
    hist.layerDeleted(doc, i);
    const l = doc.layers.orderedRemove(i);
    doc.freeLayer(l);
    doc.dirtyAll();
    hist.commit(doc);
    if (doc.current >= doc.layers.items.len) doc.current = doc.layers.items.len - 1;
    changed();
}

fn moveLayer(d: i32) void {
    const i: i32 = @intCast(doc.current);
    const j = i + d;
    if (j < 0 or j >= @as(i32, @intCast(doc.layers.items.len))) return;
    const l = doc.layers.orderedRemove(@intCast(i));
    doc.layers.insert(a, @intCast(j), l) catch return;
    hist.begin(if (d > 0) "Layer up" else "Layer down");
    hist.layerMoved(@intCast(i), @intCast(j));
    hist.commit(doc);
    doc.current = @intCast(j);
    doc.dirtyAll();
    changed();
}

// The layer drawn onto the one under it (its effects, opacity and
// blend mode drawn in), then gone
fn mergeDown() void {
    if (doc.current == 0) return;
    const top = doc.layers.items[doc.current];
    const below = doc.layers.items[doc.current - 1];
    updateEffects();
    hist.begin("Merge down");
    // the one under it becomes pixels, if it was words:
    if (below.text != null) {
        const was = history.Props.of(below);
        below.text = null;
        hist.propsChanged(below.id, was, history.Props.of(below));
    }
    const src = if (top.fx.any() and top.fx_tiles != null) top.fx_tiles.? else top.tiles;
    for (src, 0..) |tl, i| if (tl) |p| {
        const tx: i32 = @intCast(i % @as(usize, @intCast(doc.tw)));
        const ty: i32 = @intCast(i / @as(usize, @intCast(doc.tw)));
        hist.before(doc, below, tx, ty);
        const d = doc.tileOf(below, tx, ty) catch continue;
        if (top.visible) image.composeTile(d, p, top.opacity, top.blend);
    };
    hist.layerDeleted(doc, doc.current);
    _ = doc.layers.orderedRemove(doc.current);
    doc.freeLayer(top);
    doc.current -= 1;
    doc.layerChanged(below);
    hist.commit(doc);
    changed();
}

// FLATTEN: one layer of the picture as it's seen, the rest gone
fn flatten() void {
    if (doc.layers.items.len < 2 and (doc.layers.items.len == 0 or doc.layers.items[0].text == null)) return;
    updateEffects();
    const flat = doc.newLayer("Background") catch return note("Not enough memory");
    for (flat.tiles, 0..) |*tl, i| {
        const tx: i32 = @intCast(i % @as(usize, @intCast(doc.tw)));
        const ty: i32 = @intCast(i / @as(usize, @intCast(doc.tw)));
        const c = doc.composed(tx, ty) orelse continue;
        var any = false;
        for (c) |v| any = any or v >> 24 != 0;
        if (!any) continue;
        const nt = a.create(image.Tile) catch {
            doc.freeLayer(flat);
            return note("Not enough memory");
        };
        nt.* = c.*;
        tl.* = nt;
    }
    hist.begin("Flatten");
    while (doc.layers.items.len > 0) {
        const i = doc.layers.items.len - 1;
        hist.layerDeleted(doc, i);
        doc.freeLayer(doc.layers.orderedRemove(i));
    }
    doc.insertLayer(0, flat) catch {};
    hist.layerAdded(doc, 0);
    hist.commit(doc);
    doc.current = 0;
    changed();
}

// TRANSFORMS

// A layer's middle: its selection's, else its pixels'
fn layerCentre(l: *image.Layer) [2]f32 {
    if (doc.selection) |sel| return .{ @as(f32, @floatFromInt(sel.x0 + sel.x1)) / 2, @as(f32, @floatFromInt(sel.y0 + sel.y1)) / 2 };
    const b = filters.bounds(doc, l, 0) orelse return .{ @as(f32, @floatFromInt(doc.width)) / 2, @as(f32, @floatFromInt(doc.height)) / 2 };
    return .{ @as(f32, @floatFromInt(b[0] + b[2])) / 2, @as(f32, @floatFromInt(b[1] + b[3])) / 2 };
}

// Words first turned to pixels (a step of its own)
fn layerTransform(l: *image.Layer, label: []const u8, m: transform.Map) void {
    if (l.text != null) {
        propsStep("Text to pixels", l, struct {
            fn f(x: *image.Layer) void {
                x.text = null;
            }
        }.f);
    }
    transform.layer(a, doc, l, &hist, label, m) catch return note("Not enough memory");
    changed();
}

const Xform = enum { scale, rotate };
var xform: Xform = .scale;
var xform_previewing = false;
var xform_centre: [2]f32 = .{ 0, 0 };

fn xformDialog(k: Xform) void {
    const l = current() orelse return;
    xform = k;
    xform_previewing = false;
    xform_centre = layerCentre(l);
    switch (k) {
        .scale => form.open(host(), "Scale layer", &.{
            .{ .kind = .spin, .label = "Width (%)", .min = 1, .max = 1000, .value = 100 },
            .{ .kind = .spin, .label = "Height (%)", .min = 1, .max = 1000, .value = 100 },
            .{ .kind = .check, .label = "Keep proportions", .value = 1 },
        }, xformPreview, xformDone),
        .rotate => form.open(host(), "Rotate layer", &.{
            .{ .kind = .slider, .label = "Angle", .min = -180, .max = 180, .value = 0 },
        }, xformPreview, xformDone),
    }
}

fn xformMap(f: *const form.Form) ?transform.Map {
    const c = xform_centre;
    switch (xform) {
        .scale => {
            const sx = @as(f32, @floatFromInt(f.value(0))) / 100;
            const sy = if (f.value(2) != 0) sx else @as(f32, @floatFromInt(f.value(1))) / 100;
            if (sx == 1 and sy == 1) return null;
            return transform.Map.scaleAbout(c[0], c[1], sx, sy);
        },
        .rotate => {
            const deg = f.value(0);
            if (deg == 0) return null;
            return transform.Map.rotateAbout(c[0], c[1], @floatFromInt(deg));
        },
    }
}

fn xformApply(f: *const form.Form) void {
    const l = current() orelse return;
    const m = xformMap(f) orelse return;
    layerTransform(l, if (xform == .scale) "Scale layer" else "Rotate layer", m);
    xform_previewing = true;
}

// Each change: the last preview undone, the new one made
fn xformPreview(f: *const form.Form) void {
    if (xform_previewing) _ = hist.undo(doc);
    xform_previewing = false;
    xformApply(f);
    paintAll();
}

fn xformDone(ok: bool, f: *const form.Form) void {
    if (!ok) {
        if (xform_previewing) _ = hist.undo(doc);
    } else if (!xform_previewing) xformApply(f);
    xform_previewing = false;
    changed();
    paintAll();
}

// THE WHOLE PICTURE: text layers keep their words through crops and
// even resizes (moved, sized), else become pixels
var text_dx: i32 = 0;
var text_dy: i32 = 0;
var text_scale: ?f32 = 1;

fn textChange(tx: *image.Text) bool {
    const k = text_scale orelse return false;
    tx.x = @intFromFloat(@round(@as(f32, @floatFromInt(tx.x - text_dx)) * k));
    tx.y = @intFromFloat(@round(@as(f32, @floatFromInt(tx.y - text_dy)) * k));
    tx.size = @intFromFloat(std.math.clamp(@round(@as(f32, @floatFromInt(tx.size)) * k), 4, 1000));
    return true;
}

fn retext(d: *image.Doc, l: *image.Layer) void {
    textlayer.render(d, l, &fonts) catch {};
}

fn picture(label: []const u8, w: i32, h: i32, m: transform.Map) void {
    transform.picture(a, doc, &hist, label, w, h, m, textChange, retext) catch return note("Not enough memory for that size");
    doc.current = @min(doc.current, doc.layers.items.len - 1);
    changed();
    fit();
}

fn crop() void {
    const sel = doc.selection orelse return note("Select the part to keep first");
    text_dx = sel.x0;
    text_dy = sel.y0;
    text_scale = 1;
    picture("Crop", sel.x1 - sel.x0, sel.y1 - sel.y0, transform.cropMap(sel.x0, sel.y0));
}

fn turn(k: transform.Turn) void {
    text_dx = 0;
    text_dy = 0;
    text_scale = null;
    const sz = transform.turned(k, doc.width, doc.height);
    picture(if (k == .flip_h or k == .flip_v) "Flip" else "Rotate", sz[0], sz[1], transform.turnMap(k, doc.width, doc.height));
}

fn resizeDialog() void {
    form.open(host(), "Resize picture", &.{
        .{ .kind = .spin, .label = "Width", .min = 1, .max = image.max_side, .value = doc.width },
        .{ .kind = .spin, .label = "Height", .min = 1, .max = image.max_side, .value = doc.height },
        .{ .kind = .check, .label = "Keep proportions", .value = 1 },
    }, null, resizeDone);
}

fn resizeDone(ok: bool, f: *const form.Form) void {
    if (!ok) return;
    var w = f.value(0);
    var h = f.value(1);
    // proportions kept: the side changed decides:
    if (f.value(2) != 0) {
        if (w != doc.width) {
            h = @max(1, @as(i32, @intFromFloat(@round(@as(f32, @floatFromInt(doc.height)) * @as(f32, @floatFromInt(w)) / @as(f32, @floatFromInt(doc.width))))));
        } else if (h != doc.height) {
            w = @max(1, @as(i32, @intFromFloat(@round(@as(f32, @floatFromInt(doc.width)) * @as(f32, @floatFromInt(h)) / @as(f32, @floatFromInt(doc.height))))));
        }
    }
    if (w == doc.width and h == doc.height) return;
    text_dx = 0;
    text_dy = 0;
    const kx = @as(f32, @floatFromInt(w)) / @as(f32, @floatFromInt(doc.width));
    const ky = @as(f32, @floatFromInt(h)) / @as(f32, @floatFromInt(doc.height));
    text_scale = if (@abs(kx - ky) < 0.01) kx else null;
    picture("Resize", w, h, transform.resizeMap(doc.width, doc.height, w, h));
    paintAll();
}

// A property change as a step: what it was, what it is
fn propsStep(label: []const u8, l: *image.Layer, change: *const fn (*image.Layer) void) void {
    const was = history.Props.of(l);
    change(l);
    hist.begin(label);
    hist.propsChanged(l.id, was, history.Props.of(l));
    hist.commit(doc);
    doc.layerChanged(l);
    changed();
}

// The panel's live changes (opacity, blend, visibility): one step
fn panelChange(l: *image.Layer) void {
    if (pending_props == null) pending_props = .{ .id = l.id, .was = history.Props.of(l) };
}

fn panelDone() void {
    const p = pending_props orelse return;
    pending_props = null;
    const l = doc.byId(p.id) orelse return;
    hist.begin("Layer");
    hist.propsChanged(l.id, p.was, history.Props.of(l));
    hist.commit(doc);
    changed();
}

// THE CLIPBOARD: pixels of the current layer (the selected ones,
// else all it has), kept by PAINTZ itself with their place
var clip: ?struct { x0: i32, y0: i32, w: i32, h: i32, px: []u32 } = null;

fn copySelection() bool {
    const l = current() orelse return false;
    var b = [4]i32{ 0, 0, doc.width, doc.height };
    if (doc.selection) |sel| {
        b = .{ sel.x0, sel.y0, sel.x1, sel.y1 };
    } else b = filters.bounds(doc, l, 0) orelse {
        note("Nothing on this layer to copy");
        return false;
    };
    const w = b[2] - b[0];
    const h = b[3] - b[1];
    if (w <= 0 or h <= 0) return false;
    const px = a.alloc(u32, @intCast(w * h)) catch {
        note("Not enough memory");
        return false;
    };
    var y: i32 = 0;
    while (y < h) : (y += 1) {
        var x: i32 = 0;
        while (x < w) : (x += 1) {
            const inside = if (doc.selection) |sel| sel.contains(b[0] + x, b[1] + y) else true;
            px[@intCast(y * w + x)] = if (inside) doc.get(l, b[0] + x, b[1] + y) else 0;
        }
    }
    if (clip) |c| a.free(c.px);
    clip = .{ .x0 = b[0], .y0 = b[1], .w = w, .h = h, .px = px };
    note("Copied");
    return true;
}

// A new layer with the pixels at their place (in the picture)
fn paste() void {
    const c = clip orelse return note("Nothing copied yet");
    const l = doc.newLayer("Pasted") catch return note("Not enough memory");
    const x0 = std.math.clamp(c.x0, 0, @max(0, doc.width - c.w));
    const y0 = std.math.clamp(c.y0, 0, @max(0, doc.height - c.h));
    var y: i32 = 0;
    while (y < c.h and y + y0 < doc.height) : (y += 1) {
        var x: i32 = 0;
        while (x < c.w and x + x0 < doc.width) : (x += 1) {
            const v = c.px[@intCast(y * c.w + x)];
            if (v >> 24 == 0) continue;
            const tl = doc.tileOf(l, @divFloor(x + x0, image.tile), @divFloor(y + y0, image.tile)) catch {
                doc.freeLayer(l);
                return note("Not enough memory");
            };
            tl[@intCast(@mod(y + y0, image.tile) * image.tile + @mod(x + x0, image.tile))] = v;
        }
    }
    const at = @min(doc.current + 1, doc.layers.items.len);
    doc.insertLayer(at, l) catch {
        doc.freeLayer(l);
        return note("No more layers");
    };
    hist.begin("Paste");
    hist.layerAdded(doc, at);
    hist.commit(doc);
    doc.current = at;
    // ready to be moved:
    tool = .move;
    changed();
}

// SELECTION'S FILLS: Clear (erase) or the color
fn fillSelection(color: u32, erase: bool) void {
    const l = current() orelse return;
    if (l.text != null) return note("A text layer: Text to pixels first");
    var st = paint.Stroke.begin(a, doc, l, &hist, if (erase) "Clear" else "Fill", color, 255);
    st.erase = erase;
    const sel = doc.selection orelse image.Selection{ .kind = .rect, .x0 = 0, .y0 = 0, .x1 = doc.width, .y1 = doc.height };
    st.shape(.rect, @floatFromInt(sel.x0), @floatFromInt(sel.y0), @floatFromInt(sel.x1), @floatFromInt(sel.y1), 1, true, 1);
    st.finish();
    changed();
}

// DIALOGS

var filter_kind: filters.Kind = .blur;
var previewing = false;

fn filterFields(k: filters.Kind) []const form.Field {
    const S = struct {
        var f: [3]form.Field = undefined;
    };
    switch (k) {
        .blur => {
            S.f[0] = .{ .kind = .slider, .label = "Radius", .min = 1, .max = 60, .value = 4 };
            return S.f[0..1];
        },
        .pixelate => {
            S.f[0] = .{ .kind = .slider, .label = "Block size", .min = 2, .max = 64, .value = 8 };
            return S.f[0..1];
        },
        .sharpen => {
            S.f[0] = .{ .kind = .slider, .label = "Radius", .min = 1, .max = 10, .value = 2 };
            S.f[1] = .{ .kind = .slider, .label = "Amount (%)", .min = 10, .max = 300, .value = 100 };
            return S.f[0..2];
        },
        .brightness => {
            S.f[0] = .{ .kind = .slider, .label = "Brightness", .min = -100, .max = 100 };
            S.f[1] = .{ .kind = .slider, .label = "Contrast", .min = -100, .max = 100 };
            return S.f[0..2];
        },
        .hue => {
            S.f[0] = .{ .kind = .slider, .label = "Hue", .min = -180, .max = 180 };
            S.f[1] = .{ .kind = .slider, .label = "Saturation", .min = -100, .max = 100 };
            S.f[2] = .{ .kind = .slider, .label = "Lightness", .min = -100, .max = 100 };
            return S.f[0..3];
        },
        else => return &.{},
    }
}

fn paramsOf(k: filters.Kind, f: *const form.Form) filters.Params {
    return switch (k) {
        .blur => .{ .radius = f.value(0) },
        .pixelate => .{ .size = f.value(0) },
        .sharpen => .{ .radius = f.value(0), .amount = f.value(1) },
        .brightness => .{ .brightness = f.value(0), .contrast = f.value(1) },
        .hue => .{ .hue = f.value(0), .saturation = f.value(1), .lightness = f.value(2) },
        else => .{},
    };
}

fn applyFilter(k: filters.Kind, p: filters.Params) void {
    const l = current() orelse return;
    if (l.text != null) return note("A text layer: Text to pixels first");
    filters.apply(a, doc, l, &hist, k, p) catch return note("Not enough memory");
    changed();
}

fn filterDialog(k: filters.Kind) void {
    const l = current() orelse return;
    if (l.text != null) return note("A text layer: Text to pixels first");
    filter_kind = k;
    previewing = false;
    form.open(host(), filters.names[@intFromEnum(k)], filterFields(k), filterPreview, filterDone);
    // the first preview, at the dialog's first values:
    if (form.current()) |f| filterPreview(f);
}

// Each change: the last preview undone, the filter again
fn filterPreview(f: *const form.Form) void {
    if (previewing) _ = hist.undo(doc);
    previewing = false;
    applyFilter(filter_kind, paramsOf(filter_kind, f));
    previewing = true;
    paintAll();
}

fn filterDone(ok: bool, f: *const form.Form) void {
    if (!ok) {
        if (previewing) _ = hist.undo(doc);
        previewing = false;
        changed();
        return paintAll();
    }
    // the preview as it stands is the result:
    if (!previewing) applyFilter(filter_kind, paramsOf(filter_kind, f));
    previewing = false;
    paintAll();
}

// TEXT: a new text layer at x, y, or the current one's words
var text_at: ?[2]i32 = null;

var font_names: [64][]const u8 = undefined;
var font_count: usize = 0;

fn textDialog(at: ?[2]i32) void {
    const l = current();
    const editing = at == null and l != null and l.?.text != null;
    text_at = at;
    var tx: image.Text = if (editing) l.?.text.? else .{ .color = primary };
    if (!editing and at == null) text_at = .{ @divFloor(doc.width, 4), @divFloor(doc.height, 3) };
    // the fonts: the UI's, then \SYSTEM\TTF's families
    font_count = 1;
    font_names[0] = "Default";
    var chosen: i32 = 0;
    for (fonts.installedFamilies()) |fam| {
        if (font_count == font_names.len) break;
        if (std.ascii.eqlIgnoreCase(fam.name, tx.font())) chosen = @intCast(font_count);
        font_names[font_count] = fam.name;
        font_count += 1;
    }
    form.open(host(), if (editing) "Edit text" else "Text", &.{
        .{ .kind = .text, .label = "Words", .text = tx.text() },
        .{ .kind = .dropdown, .label = "Font", .items = font_names[0..font_count], .value = chosen },
        .{ .kind = .spin, .label = "Size (pixels)", .min = 4, .max = 1000, .value = tx.size },
        .{ .kind = .check, .label = "Bold", .value = @intFromBool(tx.bold) },
        .{ .kind = .check, .label = "Italic", .value = @intFromBool(tx.italic), .beside = true },
        .{ .kind = .color, .label = "Color", .value = @bitCast(tx.color) },
    }, null, textDone);
    _ = &tx;
}

fn textDone(ok: bool, f: *const form.Form) void {
    if (!ok) return;
    var tx: image.Text = .{ .size = @intCast(f.value(2)), .bold = f.value(3) != 0, .italic = f.value(4) != 0, .color = f.color(5) };
    tx.set(f.text(0));
    const fi: usize = @intCast(f.value(1));
    if (fi > 0 and fi < font_count) tx.setFont(font_names[fi]);
    if (text_at) |p| {
        tx.x = p[0];
        tx.y = p[1];
        addLayer(firstWords(tx.text()), tx);
    } else if (current()) |l| {
        const keep = l.text.?;
        tx.x = keep.x;
        tx.y = keep.y;
        const was = history.Props.of(l);
        l.text = tx;
        hist.begin("Edit text");
        // its pixels too (they're drawn from the words):
        var ty: i32 = 0;
        while (ty < doc.th) : (ty += 1) {
            var tx2: i32 = 0;
            while (tx2 < doc.tw) : (tx2 += 1) hist.before(doc, l, tx2, ty);
        }
        textlayer.render(doc, l, &fonts) catch {};
        hist.propsChanged(l.id, was, history.Props.of(l));
        hist.commit(doc);
        changed();
    }
    paintAll();
}

fn firstWords(text: []const u8) []const u8 {
    const line = std.mem.sliceTo(text, '\n');
    return line[0..@min(line.len, 30)];
}

// LAYER PROPERTIES
fn propsDialog() void {
    const l = current() orelse return;
    form.open(host(), "Layer properties", &.{
        .{ .kind = .field, .label = "Name", .text = l.name() },
        .{ .kind = .slider, .label = "Opacity (%)", .min = 0, .max = 100, .value = @divFloor(@as(i32, l.opacity) * 100 + 127, 255) },
        .{ .kind = .dropdown, .label = "Blend mode", .items = &image.Blend.names, .value = @intFromEnum(l.blend) },
        .{ .kind = .check, .label = "Visible", .value = @intFromBool(l.visible) },
    }, null, propsDone);
}

fn propsDone(ok: bool, f: *const form.Form) void {
    if (!ok) return;
    const l = current() orelse return;
    const was = history.Props.of(l);
    l.setName(f.text(0));
    l.opacity = @intCast(@divFloor(f.value(1) * 255 + 50, 100));
    l.blend = @enumFromInt(@as(u8, @intCast(f.value(2))));
    l.visible = f.value(3) != 0;
    hist.begin("Layer properties");
    hist.propsChanged(l.id, was, history.Props.of(l));
    hist.commit(doc);
    doc.layerChanged(l);
    changed();
    paintAll();
}

// EFFECTS: shown live, one step at OK
var fx_was: ?struct { id: u32, props: history.Props } = null;

fn effectsDialog() void {
    const l = current() orelse return;
    fx_was = .{ .id = l.id, .props = history.Props.of(l) };
    const e = l.fx;
    // a row of a section's switch and what's beside it, then its
    // settings (the section names them once):
    form.open(host(), "Layer effects", &.{
        .{ .kind = .check, .label = "Drop shadow", .value = @intFromBool(e.shadow) },
        .{ .kind = .slider, .label = "Horizontal", .min = -50, .max = 50, .value = e.shadow_dx },
        .{ .kind = .slider, .label = "Vertical", .min = -50, .max = 50, .value = e.shadow_dy },
        .{ .kind = .slider, .label = "Blur", .min = 0, .max = 40, .value = e.shadow_blur },
        .{ .kind = .slider, .label = "Opacity (%)", .min = 0, .max = 100, .value = e.shadow_opacity },
        .{ .kind = .color, .label = "Color", .value = @bitCast(e.shadow_color) },
        .{ .kind = .check, .label = "Bevel", .value = @intFromBool(e.bevel) },
        .{ .kind = .check, .label = "Pressed in", .value = @intFromBool(e.bevel_down), .beside = true },
        .{ .kind = .slider, .label = "Size", .min = 1, .max = 40, .value = e.bevel_size },
        .{ .kind = .slider, .label = "Depth (%)", .min = 10, .max = 400, .value = e.bevel_depth },
        .{ .kind = .slider, .label = "Soften", .min = 0, .max = 16, .value = e.bevel_soften },
        .{ .kind = .slider, .label = "Light angle", .min = 0, .max = 359, .value = e.bevel_angle },
        .{ .kind = .color, .label = "Highlight", .value = @bitCast(e.bevel_light) },
        .{ .kind = .color, .label = "Shadow", .value = @bitCast(e.bevel_dark), .beside = true },
        .{ .kind = .check, .label = "Stroke", .value = @intFromBool(e.stroke) },
        .{ .kind = .check, .label = "Inside", .value = @intFromBool(e.stroke_inside), .beside = true },
        .{ .kind = .color, .label = "Color", .value = @bitCast(e.stroke_color), .beside = true },
        .{ .kind = .slider, .label = "Size", .min = 1, .max = 40, .value = e.stroke_size },
    }, effectsPreview, effectsDone);
}

fn fxOf(f: *const form.Form) image.Effects {
    return .{
        .shadow = f.value(0) != 0,
        .shadow_dx = @intCast(f.value(1)),
        .shadow_dy = @intCast(f.value(2)),
        .shadow_blur = @intCast(f.value(3)),
        .shadow_opacity = @intCast(f.value(4)),
        .shadow_color = f.color(5),
        .bevel = f.value(6) != 0,
        .bevel_down = f.value(7) != 0,
        .bevel_size = @intCast(f.value(8)),
        .bevel_depth = @intCast(@min(255, f.value(9))),
        .bevel_soften = @intCast(f.value(10)),
        .bevel_angle = @intCast(f.value(11)),
        .bevel_light = f.color(12),
        .bevel_dark = f.color(13),
        .stroke = f.value(14) != 0,
        .stroke_inside = f.value(15) != 0,
        .stroke_color = f.color(16),
        .stroke_size = @intCast(f.value(17)),
    };
}

fn effectsPreview(f: *const form.Form) void {
    const w = fx_was orelse return;
    const l = doc.byId(w.id) orelse return;
    l.fx = fxOf(f);
    doc.layerChanged(l);
    paintAll();
}

fn effectsDone(ok: bool, f: *const form.Form) void {
    const w = fx_was orelse return;
    fx_was = null;
    const l = doc.byId(w.id) orelse return;
    if (!ok) {
        w.props.apply(l);
        doc.layerChanged(l);
        return paintAll();
    }
    l.fx = fxOf(f);
    hist.begin("Effects");
    hist.propsChanged(l.id, w.props, history.Props.of(l));
    hist.commit(doc);
    doc.layerChanged(l);
    changed();
    paintAll();
}

fn pickColor(which: *u32) void {
    color_target = which;
    colordialog.open(host(), "Color", which.* & 0xFFFFFF, colorPicked);
}

var color_target: ?*u32 = null;

fn colorPicked(rgb: u32) void {
    const p = color_target orelse return;
    p.* = 0xFF000000 | rgb;
    color_target = null;
    paintAll();
}

// THE VIEW

fn setZoom(z: f32, ax: i32, ay: i32) void {
    const fx: f32 = @floatFromInt(ax - canvas_r.left);
    const fy: f32 = @floatFromInt(ay - canvas_r.top);
    // the picture's point under the anchor stays there:
    const px = vx + fx / zoom;
    const py = vy + fy / zoom;
    zoom = std.math.clamp(z, zooms[0], zooms[zooms.len - 1]);
    vx = px - fx / zoom;
    vy = py - fy / zoom;
    clampView();
}

fn zoomStep(d: i32, ax: i32, ay: i32) void {
    var i: usize = 0;
    if (d > 0) {
        while (i < zooms.len and zooms[i] <= zoom + 0.001) i += 1;
        if (i < zooms.len) setZoom(zooms[i], ax, ay);
    } else {
        i = zooms.len;
        while (i > 0 and zooms[i - 1] >= zoom - 0.001) i -= 1;
        if (i > 0) setZoom(zooms[i - 1], ax, ay);
    }
}

fn fit() void {
    const cw: f32 = @floatFromInt(@max(1, canvas_r.width() - s.px(16)));
    const ch: f32 = @floatFromInt(@max(1, canvas_r.height() - s.px(16)));
    zoom = @min(1, @min(cw / @as(f32, @floatFromInt(doc.width)), ch / @as(f32, @floatFromInt(doc.height))));
    zoom = @max(zoom, zooms[0]);
    clampView();
}

// Smaller than the canvas: in its middle; else not past its edges
fn clampView() void {
    const cw = @as(f32, @floatFromInt(canvas_r.width())) / zoom;
    const ch = @as(f32, @floatFromInt(canvas_r.height())) / zoom;
    const dw: f32 = @floatFromInt(doc.width);
    const dh: f32 = @floatFromInt(doc.height);
    vx = if (dw <= cw) -(cw - dw) / 2 else std.math.clamp(vx, 0, dw - cw);
    vy = if (dh <= ch) -(ch - dh) / 2 else std.math.clamp(vy, 0, dh - ch);
}

// A screen point's picture coordinates
fn toDoc(x: i32, y: i32) [2]f32 {
    return .{ vx + @as(f32, @floatFromInt(x - canvas_r.left)) / zoom, vy + @as(f32, @floatFromInt(y - canvas_r.top)) / zoom };
}

fn docToScreen(x: f32, y: f32) [2]f32 {
    return .{ @as(f32, @floatFromInt(canvas_r.left)) + (x - vx) * zoom, @as(f32, @floatFromInt(canvas_r.top)) + (y - vy) * zoom };
}

// A picture rectangle on the screen (cut to the canvas)
fn toScreen(x0: f32, y0: f32, x1: f32, y1: f32) Rect {
    const r = Rect{
        .left = canvas_r.left + @as(i32, @intFromFloat(@floor((x0 - vx) * zoom))) - 1,
        .top = canvas_r.top + @as(i32, @intFromFloat(@floor((y0 - vy) * zoom))) - 1,
        .right = canvas_r.left + @as(i32, @intFromFloat(@ceil((x1 - vx) * zoom))) + 2,
        .bottom = canvas_r.top + @as(i32, @intFromFloat(@ceil((y1 - vy) * zoom))) + 2,
    };
    return r.intersect(canvas_r);
}

fn hbar() gdi.scrollbar.Bar {
    const total: i32 = @intFromFloat(@as(f32, @floatFromInt(doc.width)) * zoom);
    return .{ .min = 0, .max = @max(0, total - 1), .page = @intCast(@max(1, canvas_r.width())), .pos = @intFromFloat(@max(0, vx * zoom)) };
}

fn vbar() gdi.scrollbar.Bar {
    const total: i32 = @intFromFloat(@as(f32, @floatFromInt(doc.height)) * zoom);
    return .{ .min = 0, .max = @max(0, total - 1), .page = @intCast(@max(1, canvas_r.height())), .pos = @intFromFloat(@max(0, vy * zoom)) };
}

// LAYOUT

const panel_w = 250;
const tool_cell = 34;
const tool_margin = 3; // each side of the tools' columns

// The tools in columns of as many as fit the height (a second column
// at a large scale or a low window, so none is out of reach)
var tool_rows: usize = tool_names.len;

fn toolColumns(height: i32) usize {
    const room: usize = @intCast(@max(1, @divFloor(height - s.px(12), s.px(tool_cell))));
    tool_rows = @min(room, tool_names.len);
    return (tool_names.len + tool_rows - 1) / tool_rows;
}

fn layout() void {
    ui.t = t;
    ui.s = s;
    const all = win.surface.bounds();
    const top = s.px(menubar.height);
    mb.rect = .{ .left = 0, .top = 0, .right = all.right, .bottom = top };
    mb.layout(&ui);
    tb.rect = .{ .left = 0, .top = top, .right = all.right, .bottom = top + s.px(toolbar.height) };
    tb.layout(&ui);
    const body_top = tb.rect.bottom;
    status_r = .{ .left = 0, .top = all.bottom - s.px(uikit.status_height), .right = all.right, .bottom = all.bottom };
    const cols: i32 = @intCast(toolColumns(status_r.top - body_top));
    tools_r = .{ .left = 0, .top = body_top, .right = cols * s.px(tool_cell) + 2 * s.px(tool_margin), .bottom = status_r.top };
    panel_r = .{ .left = all.right - s.px(panel_w), .top = body_top, .right = all.right, .bottom = status_r.top };
    const sb = gdi.scrollbar.thickness(s);
    canvas_r = .{ .left = tools_r.right, .top = body_top, .right = panel_r.left - sb, .bottom = status_r.top - sb };
    hbar_r = .{ .left = canvas_r.left, .top = canvas_r.bottom, .right = canvas_r.right, .bottom = canvas_r.bottom + sb };
    vbar_r = .{ .left = canvas_r.right, .top = canvas_r.top, .right = canvas_r.right + sb, .bottom = canvas_r.bottom };
    // THE PANEL: colors, the tool's settings, the layers:
    const p = s.px(10);
    var l = uikit.Layout.init(s, .{ .left = panel_r.left + p, .top = panel_r.top + p, .right = panel_r.right - p, .bottom = panel_r.bottom - p });
    label_count = 0;
    l.row(44);
    colors_r = l.cell(0);
    primary_r = Rect.xywh(colors_r.left, colors_r.top, s.px(30), s.px(30));
    secondary_r = Rect.xywh(colors_r.left + s.px(16), colors_r.top + s.px(14), s.px(30), s.px(30));
    swap_r = Rect.xywh(colors_r.left + s.px(54), colors_r.top + s.px(4), s.px(60), s.px(20));
    // Reset tool: on the colors' row, at its right
    const rw = s.px(86);
    ui.get(w_reset).rect = Rect.xywh(colors_r.right - rw, colors_r.top + @divFloor(colors_r.height() - s.px(Theme.button_height), 2), rw, s.px(Theme.button_height));
    for ([_]struct { w: usize, label: []const u8 }{
        .{ .w = w_size, .label = "Size" },
        .{ .w = w_hard, .label = "Hardness" },
        .{ .w = w_opacity, .label = "Opacity" },
        .{ .w = w_tol, .label = "Tolerance" },
    }) |row| {
        l.row(Theme.row_height + 2);
        labels[label_count] = .{ .r = l.cell(64), .text = row.label };
        label_count += 1;
        ui.get(row.w).rect = l.cell(0);
    }
    l.row(Theme.check_size + 6);
    ui.get(w_filled).rect = l.cell(110);
    ui.get(w_contig).rect = l.cell(0);
    l.row(Theme.check_size + 6);
    ui.get(w_radial).rect = l.cell(0);
    l.space(8);
    l.row(Theme.row_height + 2);
    labels[label_count] = .{ .r = l.cell(64), .text = "Layer" };
    label_count += 1;
    ui.get(w_lopacity).rect = l.cell(0);
    l.row(Theme.field_height);
    labels[label_count] = .{ .r = l.cell(64), .text = "Blend" };
    label_count += 1;
    ui.get(w_blend).rect = l.cell(0);
    // the buttons at the bottom, the list above them:
    const bh = s.px(Theme.button_height);
    const bw = @divFloor(panel_r.width() - 2 * p - 2 * s.px(4), 3);
    for (layer_buttons, 0..) |bi, k| {
        const row: i32 = @intCast(k / 3);
        const col: i32 = @intCast(k % 3);
        ui.get(bi).rect = Rect.xywh(panel_r.left + p + col * (bw + s.px(4)), panel_r.bottom - p - (2 - row) * bh - (1 - row) * s.px(4), bw, bh);
    }
    layers_r = .{ .left = panel_r.left + p, .top = l.bottom() + s.px(8), .right = panel_r.right - p, .bottom = ui.get(layer_buttons[0]).rect.top - s.px(8) };
    clampView();
}

fn buildPanel() void {
    var w: uikit.Widget = .{ .kind = .button };
    w.set("Reset tool");
    w_reset = ui.add(w);
    w_size = ui.add(.{ .kind = .slider, .min = 1, .max = 200 });
    w_hard = ui.add(.{ .kind = .slider, .min = 0, .max = 100 });
    w_opacity = ui.add(.{ .kind = .slider, .min = 1, .max = 100 });
    w_tol = ui.add(.{ .kind = .slider, .min = 0, .max = 255 });
    w = .{ .kind = .check };
    w.set("Fill shapes");
    w_filled = ui.add(w);
    w = .{ .kind = .check };
    w.set("Contiguous");
    w_contig = ui.add(w);
    w = .{ .kind = .check };
    w.set("Radial gradient");
    w_radial = ui.add(w);
    resetTool();
    w_lopacity = ui.add(.{ .kind = .slider, .min = 0, .max = 100, .pos = 100 });
    w_blend = ui.add(.{ .kind = .dropdown, .items = &image.Blend.names, .sel = 0 });
    for (&layer_buttons, layer_button_names) |*bi, name| {
        w = .{ .kind = .button };
        w.set(name);
        bi.* = ui.add(w);
    }
}

// A SLIDER'S NUMBER over its handle while it moves (the panel has no
// room for it beside), gone a moment after
var value_tip: ?struct { w: usize, until: u64 } = null;

fn showValue(i: usize) void {
    const sliders = [_]usize{ w_size, w_hard, w_opacity, w_tol, w_lopacity };
    for (sliders) |x| if (x == i) {
        // kept while it keeps moving (the mouse, keys, the wheel):
        value_tip = .{ .w = i, .until = zdos.millis() + 1200 };
        return;
    };
}

fn valueTick(now: u64) void {
    const v = value_tip orelse return;
    if (now < v.until) return;
    value_tip = null;
    paintPanel();
}

fn drawValue(c: *gdi.Canvas) void {
    const v = value_tip orelse return;
    const f = ui.ui() orelse return;
    const w = ui.get(v.w);
    var b: [16]u8 = undefined;
    const pct = v.w == w_hard or v.w == w_opacity or v.w == w_lopacity;
    const text = std.fmt.bufPrint(&b, "{d}{s}", .{ w.pos, if (pct) "%" else "" }) catch return;
    const span: f32 = @floatFromInt(@max(1, w.max - w.min));
    const k = @as(f32, @floatFromInt(w.pos - w.min)) / span;
    const cx = w.rect.left + @as(i32, @intFromFloat(k * @as(f32, @floatFromInt(w.rect.width()))));
    const bw = f.measure(text) + s.px(12);
    const bh = s.px(20);
    var box = Rect.xywh(cx - @divFloor(bw, 2), w.rect.top - bh - s.px(2), bw, bh);
    // inside the panel:
    if (box.left < panel_r.left + s.px(2)) box = box.offset(panel_r.left + s.px(2) - box.left, 0);
    if (box.right > panel_r.right - s.px(2)) box = box.offset(panel_r.right - s.px(2) - box.right, 0);
    c.fill(box, t.face);
    c.frame(box, s.line(1), t.border);
    ui.textMid(c, f, box, box.left + s.px(6), text, t.text);
}

// The tools' settings as at the start (the colors kept)
fn resetTool() void {
    ui.get(w_size).pos = 8;
    ui.get(w_hard).pos = 80;
    ui.get(w_opacity).pos = 100;
    ui.get(w_tol).pos = 32;
    ui.get(w_filled).checked = false;
    ui.get(w_contig).checked = true;
    ui.get(w_radial).checked = false;
}

// The panel's layer settings from the current layer
fn syncPanel() void {
    const l = current() orelse return;
    ui.get(w_lopacity).pos = @divFloor(@as(i32, l.opacity) * 100 + 127, 255);
    ui.get(w_blend).sel = @intFromEnum(l.blend);
    _ = tb.setEnabled(id(.undo), hist.canUndo());
    _ = tb.setEnabled(id(.redo), hist.canRedo());
}

// DRAWING

fn paintAll() void {
    ui.t = t;
    ui.s = s;
    updateEffects();
    layer_box = layerBox();
    var c = gdi.Canvas.init(&win.surface, null);
    const all = win.surface.bounds();
    c.fill(all, t.background);
    mb.draw(&c, &ui);
    tb.draw(&c, &ui);
    drawTools(&c);
    drawPanel(&c);
    drawCanvas(canvas_r);
    gdi.scrollbar.draw(&c, hbar_r, false, hbar(), .none, if (drag == .hthumb) .thumb else .none, t, s);
    gdi.scrollbar.draw(&c, vbar_r, true, vbar(), .none, if (drag == .vthumb) .thumb else .none, t, s);
    c.fill(.{ .left = vbar_r.left, .top = hbar_r.top, .right = vbar_r.right, .bottom = hbar_r.bottom }, t.face);
    drawStatus(&c);
    ui.drawOverlays(&c);
    tb.drawTip(&c, &ui);
    drawTip(&c);
    drawValue(&c);
    client.present(&win, all) catch {};
}

// Only the right panel and the status bar (a tool's setting, a
// slider's number); the whole window when the blend list is open or
// was (it reaches over the canvas)
var drop_was_open = false;

fn paintPanel() void {
    const open = ui.get(w_blend).open;
    if (open or drop_was_open) {
        drop_was_open = open;
        return paintAll();
    }
    ui.t = t;
    ui.s = s;
    var c = gdi.Canvas.init(&win.surface, null);
    drawPanel(&c);
    drawValue(&c);
    drawStatus(&c);
    client.present(&win, panel_r) catch {};
    client.present(&win, status_r) catch {};
}

// Only the menu bar (a menu opened, closed, the pointer over it)
fn paintBar() void {
    var c = gdi.Canvas.init(&win.surface, null);
    mb.draw(&c, &ui);
    client.present(&win, mb.rect) catch {};
}

// THE CURRENT LAYER'S EDGES: its pixels' bounds (none: empty, or
// the whole picture, nothing to show), found from its tiles: the
// tiles' bounds, then the pixels of the tiles on their edges
var layer_box: ?[4]i32 = null;

fn layerBox() ?[4]i32 {
    const l = current() orelse return null;
    const b = contentBox(l) orelse return null;
    if (b[0] == 0 and b[1] == 0 and b[2] == doc.width and b[3] == doc.height) return null;
    return b;
}

// A layer's pixels' bounds (null: none)
fn contentBox(l: *const image.Layer) ?[4]i32 {
    const tile = image.tile;
    const tw: usize = @intCast(doc.tw);
    var t0 = [2]i32{ doc.tw, doc.th };
    var t1 = [2]i32{ -1, -1 };
    for (l.tiles, 0..) |tl, i| if (tl != null) {
        const tx: i32 = @intCast(i % tw);
        const ty: i32 = @intCast(i / tw);
        t0 = .{ @min(t0[0], tx), @min(t0[1], ty) };
        t1 = .{ @max(t1[0], tx), @max(t1[1], ty) };
    };
    if (t1[0] < 0) return null;
    var b = [4]i32{ doc.width, doc.height, 0, 0 };
    var ty = t0[1];
    while (ty <= t1[1]) : (ty += 1) {
        var tx = t0[0];
        while (tx <= t1[0]) : (tx += 1) {
            // only the tiles on the bounds' edges can hold its pixels' edges:
            if (tx != t0[0] and tx != t1[0] and ty != t0[1] and ty != t1[1]) continue;
            const p = l.tiles[doc.tileIndex(tx, ty)] orelse continue;
            for (p, 0..) |v, k| if (v >> 24 != 0) {
                const x = tx * tile + @as(i32, @intCast(k % tile));
                const y = ty * tile + @as(i32, @intCast(k / tile));
                b = .{ @min(b[0], x), @min(b[1], y), @max(b[2], x + 1), @max(b[3], y + 1) };
            };
        }
    }
    if (b[2] <= b[0]) return null;
    return .{ @max(0, b[0]), @max(0, b[1]), @min(doc.width, b[2]), @min(doc.height, b[3]) };
}

// The top visible text layer with x, y inside its words' bounds
fn textLayerAt(x: i32, y: i32) ?usize {
    var i = doc.layers.items.len;
    while (i > 0) {
        i -= 1;
        const l = doc.layers.items[i];
        if (l.text == null or !l.visible) continue;
        const b = contentBox(l) orelse continue;
        if (x >= b[0] and y >= b[1] and x < b[2] and y < b[3]) return i;
    }
    return null;
}

// A rectangle's outline in 4-pixel dashes, yellow and black
fn dashed(c: *gdi.Canvas, p0: [2]f32, p1: [2]f32) void {
    const x0: i32 = @intFromFloat(@floor(p0[0]) - 1);
    const y0: i32 = @intFromFloat(@floor(p0[1]) - 1);
    const x1: i32 = @intFromFloat(@ceil(p1[0]));
    const y1: i32 = @intFromFloat(@ceil(p1[1]));
    const dash = s.px(4);
    var x = x0;
    while (x <= x1) : (x += 1) {
        const col: u32 = if (@mod(@divFloor(x - x0, dash), 2) == 0) 0xFFD800 else 0x000000;
        c.fill(Rect.xywh(x, y0, 1, 1), col);
        c.fill(Rect.xywh(x, y1, 1, 1), col);
    }
    var y = y0;
    while (y <= y1) : (y += 1) {
        const col: u32 = if (@mod(@divFloor(y - y0, dash), 2) == 0) 0xFFD800 else 0x000000;
        c.fill(Rect.xywh(x0, y, 1, 1), col);
        c.fill(Rect.xywh(x1, y, 1, 1), col);
    }
}

// Only part of the canvas (a stroke's, the brush's outline)
fn paintCanvas(r: Rect) void {
    updateEffects();
    const part = r.intersect(canvas_r);
    if (part.isEmpty()) return;
    drawCanvas(part);
    var c = gdi.Canvas.init(&win.surface, null);
    drawStatus(&c);
    client.present(&win, part) catch {};
    client.present(&win, status_r) catch {};
}

fn checker(x: i32, y: i32) u32 {
    const k = @divFloor(x, s.px(8)) + @divFloor(y, s.px(8));
    return if (@mod(k, 2) == 0) 0xFFFFFF else 0xCCCCCC;
}

fn drawCanvas(r: Rect) void {
    const out = r.intersect(canvas_r);
    const outside = gdi.mix(t.background, 0x000000, 40);
    var y = out.top;
    while (y < out.bottom) : (y += 1) {
        const row = win.surface.row(y);
        const fy = vy + @as(f32, @floatFromInt(y - canvas_r.top)) / zoom;
        const dy: i32 = @intFromFloat(@floor(fy));
        var x = out.left;
        while (x < out.right) : (x += 1) {
            const fx = vx + @as(f32, @floatFromInt(x - canvas_r.left)) / zoom;
            const dx: i32 = @intFromFloat(@floor(fx));
            if (dx < 0 or dy < 0 or dx >= doc.width or dy >= doc.height) {
                row[@intCast(x)] = outside;
                continue;
            }
            const p = doc.pixel(dx, dy);
            const al = p >> 24;
            row[@intCast(x)] = if (al == 255) p & 0xFFFFFF else if (al == 0) checker(x, y) else gdi.mix(checker(x, y), p & 0xFFFFFF, @intCast(al));
        }
    }
    var only = gdi.Region.init(a);
    defer only.deinit();
    only.set(out) catch return;
    var c = gdi.Canvas.init(&win.surface, &only);
    // the selection's outline:
    if (doc.selection) |sel| {
        const sr = toScreen(@floatFromInt(sel.x0), @floatFromInt(sel.y0), @floatFromInt(sel.x1), @floatFromInt(sel.y1)).inset(1);
        if (sel.kind == .rect) {
            c.frame(sr, 1, 0x000000);
            c.frame(sr.inset(1), 1, 0xFFFFFF);
        } else {
            c.frameRound(sr, @floatFromInt(@min(sr.width(), sr.height()) >> 1), 1, 0x000000);
            c.frameRound(sr.inset(1), @floatFromInt(@min(sr.width(), sr.height()) >> 1), 1, 0xFFFFFF);
        }
    }
    // the gradient being dragged: its line:
    if (drag == .gradient) {
        const g = drag.gradient;
        const a0 = docToScreen(g.x0, g.y0);
        const a1 = docToScreen(g.x1, g.y1);
        c.polyline(&.{ a0, a1 }, 3, 0x000000);
        c.polyline(&.{ a0, a1 }, 1, 0xFFFFFF);
    }
    // the current layer's edges, dashed yellow and black:
    if (layer_box) |b| dashed(&c, docToScreen(@floatFromInt(b[0]), @floatFromInt(b[1])), docToScreen(@floatFromInt(b[2]), @floatFromInt(b[3])));
    // the brush's outline under the pointer:
    if (brushTool() and canvas_r.contains(mouse[0], mouse[1])) {
        const rr = brushRadius() * zoom;
        if (rr >= 2) {
            const ri: i32 = @intFromFloat(rr);
            const br = Rect.xywh(mouse[0] - ri, mouse[1] - ri, 2 * ri, 2 * ri);
            c.frameRound(br, rr, 1, 0x000000);
            c.frameRound(br.inset(1), rr - 1, 1, 0xFFFFFF);
        }
    }
}

fn brushTool() bool {
    return switch (tool) {
        .pencil, .brush, .airbrush, .eraser, .smudge => true,
        else => false,
    };
}

fn brushRadius() f32 {
    return @as(f32, @floatFromInt(ui.get(w_size).pos)) / 2;
}

fn toolRect(i: usize) Rect {
    const cell = s.px(tool_cell);
    const col: i32 = @intCast(i / tool_rows);
    const row: i32 = @intCast(i % tool_rows);
    return Rect.xywh(tools_r.left + s.px(tool_margin) + col * cell, tools_r.top + s.px(6) + row * cell, cell, cell);
}

// A tool's tip: its name and key, shown once the pointer has rested
// on it a moment
var tip_tool: ?usize = null;
var tip_since: u64 = 0;
var tip_shown = false;
var tip_quiet = false; // clicked: no tip until another tool
const tip_delay = 600;

fn toolAt(x: i32, y: i32) ?usize {
    if (!tools_r.contains(x, y)) return null;
    for (0..tool_names.len) |i| if (toolRect(i).contains(x, y)) return i;
    return null;
}

// The pointer over the tools (or off them): the tip to show later,
// or hidden now
fn tipFollow(x: i32, y: i32) void {
    const at = toolAt(x, y);
    if (at == tip_tool) return;
    tip_tool = at;
    tip_quiet = false;
    tip_since = zdos.millis();
    if (tip_shown) {
        tip_shown = false;
        paintAll();
    }
}

fn tipTick(now: u64) void {
    if (tip_tool == null or tip_shown or tip_quiet or now -% tip_since < tip_delay) return;
    tip_shown = true;
    paintAll();
}

fn drawTip(c: *gdi.Canvas) void {
    if (!tip_shown) return;
    const i = tip_tool orelse return;
    const f = ui.ui() orelse return;
    const text = tool_names[i];
    const r = toolRect(i);
    const w = f.measure(text) + s.px(12);
    const h = s.px(22);
    const box = Rect.xywh(r.right + s.px(4), r.top + @divFloor(r.height() - h, 2), w, h);
    c.fill(box, t.face);
    c.frame(box, s.line(1), t.border);
    ui.textMid(c, f, box, box.left + s.px(6), text, t.text);
}

fn drawTools(c: *gdi.Canvas) void {
    c.fill(tools_r, t.panel);
    for (0..tool_names.len) |i| {
        const r = toolRect(i);
        const k: Tool = @enumFromInt(i);
        if (k == tool) c.fillRound(r.inset(s.px(2)), @floatFromInt(s.px(3)), t.selection);
        const ink = if (k == tool) t.selection_text else t.text;
        drawToolIcon(c, r.inset(s.px(6)), k, ink);
    }
}

// The tools' pictures, in strokes
fn drawToolIcon(c: *gdi.Canvas, r: Rect, k: Tool, ink: u32) void {
    const lw: f32 = @floatFromInt(@max(1, s.line(1)));
    const l: f32 = @floatFromInt(r.left);
    const tp: f32 = @floatFromInt(r.top);
    const w: f32 = @floatFromInt(r.width());
    const h: f32 = @floatFromInt(r.height());
    const P = struct {
        fn p(x: f32, y: f32) [2]f32 {
            return .{ x, y };
        }
    }.p;
    switch (k) {
        .move => {
            c.polyline(&.{ P(l + w / 2, tp), P(l + w / 2, tp + h) }, lw, ink);
            c.polyline(&.{ P(l, tp + h / 2), P(l + w, tp + h / 2) }, lw, ink);
            c.polyline(&.{ P(l + w / 2 - 3, tp + 3), P(l + w / 2, tp), P(l + w / 2 + 3, tp + 3) }, lw, ink);
            c.polyline(&.{ P(l + w / 2 - 3, tp + h - 3), P(l + w / 2, tp + h), P(l + w / 2 + 3, tp + h - 3) }, lw, ink);
        },
        .select_rect => {
            var x = l;
            while (x < l + w) : (x += 4) {
                c.polyline(&.{ P(x, tp), P(@min(l + w, x + 2), tp) }, lw, ink);
                c.polyline(&.{ P(x, tp + h), P(@min(l + w, x + 2), tp + h) }, lw, ink);
            }
            var y = tp;
            while (y < tp + h) : (y += 4) {
                c.polyline(&.{ P(l, y), P(l, @min(tp + h, y + 2)) }, lw, ink);
                c.polyline(&.{ P(l + w, y), P(l + w, @min(tp + h, y + 2)) }, lw, ink);
            }
        },
        .select_ellipse => c.frameRound(r, w / 2, lw, ink),
        .pencil => {
            // a wooden body, its sharpened end, the graphite:
            const wood = gdi.mix(t.panel, ink, 120);
            icon(r, &.{ D(0.24, -0.15), D(0.86, -0.15), D(0.86, 0.15), D(0.24, 0.15) }, ink);
            icon(r, &.{ D(0.86, -0.15), D(1.0, -0.15), D(1.0, 0.15), D(0.86, 0.15) }, wood);
            icon(r, &.{ D(0.0, 0.0), D(0.24, -0.15), D(0.24, 0.15) }, wood);
            icon(r, &.{ D(0.0, 0.0), D(0.09, -0.056), D(0.09, 0.056) }, ink);
        },
        .brush => {
            // a handle, its metal band, the bristles to a point:
            icon(r, &.{ D(0.55, -0.06), D(1.0, -0.045), D(1.0, 0.045), D(0.55, 0.06) }, ink);
            icon(r, &.{ D(0.42, -0.12), D(0.55, -0.12), D(0.55, 0.12), D(0.42, 0.12) }, gdi.mix(t.panel, ink, 150));
            icon(r, &.{ D(0.0, 0.0), D(0.06, -0.05), D(0.14, -0.11), D(0.24, -0.16), D(0.33, -0.17), D(0.42, -0.12), D(0.42, 0.12), D(0.33, 0.17), D(0.24, 0.16), D(0.14, 0.11), D(0.06, 0.05) }, ink);
        },
        .airbrush => {
            c.fillRound(Rect.xywh(r.left, r.top + @as(i32, @intFromFloat(h * 0.4)), @intFromFloat(w * 0.55), @intFromFloat(h * 0.6)), 2, ink);
            var i: i32 = 0;
            while (i < 5) : (i += 1) c.fill(Rect.xywh(r.left + @as(i32, @intFromFloat(w * 0.65)) + @mod(i * 7, 9), r.top + @mod(i * 5, 9), s.line(1), s.line(1)), ink);
        },
        .eraser => {
            c.polyline(&.{ P(l, tp + h * 0.7), P(l + w * 0.5, tp + h * 0.2), P(l + w, tp + h * 0.55), P(l + w * 0.6, tp + h), P(l + w * 0.3, tp + h), P(l, tp + h * 0.7) }, lw, ink);
        },
        .smudge => {
            // a hand pointing down: the finger, its nail, its crease,
            // the fist with a line between the fingers:
            const bg = if (k == tool) t.selection else t.panel;
            var finger: [40][2]f32 = undefined;
            icon(r, capsule(&finger, 0.1, 0.6, 0.11), ink);
            var fist: [40][2]f32 = undefined;
            icon(r, capsule(&fist, 0.66, 0.9, 0.27), ink);
            var nail: [40][2]f32 = undefined;
            icon(r, capsule(&nail, 0.1, 0.18, 0.06), gdi.mix(ink, bg, 100));
            icon(r, &.{ D(0.5, -0.11), D(0.53, -0.11), D(0.53, 0.11), D(0.5, 0.11) }, bg);
            icon(r, &.{ D(0.6, 0.0), D(0.95, 0.0), D(0.95, 0.03), D(0.6, 0.03) }, bg);
        },
        .gradient => {
            var i: i32 = 0;
            const n: i32 = 5;
            while (i < n) : (i += 1) {
                const x0 = r.left + @divFloor(r.width() * i, n);
                const x1 = r.left + @divFloor(r.width() * (i + 1), n);
                c.fill(.{ .left = x0, .top = r.top + @divFloor(r.height(), 5), .right = x1, .bottom = r.bottom - @divFloor(r.height(), 5) }, gdi.mix(ink, t.panel, @intCast(@divFloor(255 * i, n - 1))));
            }
            c.frame(.{ .left = r.left, .top = r.top + @divFloor(r.height(), 5), .right = r.right, .bottom = r.bottom - @divFloor(r.height(), 5) }, s.line(1), ink);
        },
        .fill => {
            c.polyline(&.{ P(l + w * 0.2, tp + h * 0.45), P(l + w * 0.55, tp + h * 0.1), P(l + w * 0.95, tp + h * 0.5), P(l + w * 0.55, tp + h * 0.9), P(l + w * 0.2, tp + h * 0.45) }, lw, ink);
            c.fillRound(Rect.xywh(r.left, r.top + @as(i32, @intFromFloat(h * 0.55)), @intFromFloat(w * 0.25), @intFromFloat(h * 0.4)), w * 0.12, ink);
        },
        .picker => {
            c.polyline(&.{ P(l, tp + h), P(l + w * 0.6, tp + h * 0.4) }, lw, ink);
            c.fillRound(Rect.xywh(r.left + @as(i32, @intFromFloat(w * 0.55)), r.top, @intFromFloat(w * 0.45), @intFromFloat(h * 0.45)), w * 0.2, ink);
        },
        .line => c.polyline(&.{ P(l, tp + h), P(l + w, tp) }, lw, ink),
        .rect => c.frame(r, s.line(1), ink),
        .ellipse => c.frameRound(Rect.xywh(r.left, r.top + @divFloor(r.height(), 6), r.width(), @divFloor(r.height() * 2, 3)), w / 2, lw, ink),
        .text => {
            // a bar and its stem, filled (no line ends showing):
            icon(r, &.{ .{ 0.12, 0.1 }, .{ 0.88, 0.1 }, .{ 0.88, 0.26 }, .{ 0.12, 0.26 } }, ink);
            icon(r, &.{ .{ 0.42, 0.26 }, .{ 0.58, 0.26 }, .{ 0.58, 0.92 }, .{ 0.42, 0.92 } }, ink);
        },
    }
}

// TOOL PICTURES: shapes along the box's diagonal, u from the tip (at
// the bottom left, 0) to the end (top right, 1), v across it
fn D(u: f32, v: f32) [2]f32 {
    const tip = [2]f32{ 0.08, 0.92 };
    const end = [2]f32{ 0.92, 0.08 };
    const n = [2]f32{ 0.7071, 0.7071 };
    return .{ tip[0] + u * (end[0] - tip[0]) + v * n[0], tip[1] + u * (end[1] - tip[1]) + v * n[1] };
}

// A bar of radius rad from u at from to u at to, its ends round
fn capsule(out: *[40][2]f32, from: f32, to: f32, rad: f32) []const [2]f32 {
    // in u, v: half circles, the tip's end then the far end:
    const len = 1.1879; // the diagonal's length in the box
    const k = rad / len;
    var n: usize = 0;
    for (0..20) |i| {
        const a0 = std.math.pi / 2.0 + std.math.pi * @as(f32, @floatFromInt(i)) / 19.0;
        out[n] = D(from + k * @cos(a0), rad * @sin(a0));
        n += 1;
    }
    for (0..20) |i| {
        const a0 = -std.math.pi / 2.0 + std.math.pi * @as(f32, @floatFromInt(i)) / 19.0;
        out[n] = D(to + k * @cos(a0), rad * @sin(a0));
        n += 1;
    }
    return out[0..n];
}

// A polygon (box units) filled in r, smoothed: 4 x 4 samples a pixel
fn icon(r: Rect, pts: []const [2]f32, color: u32) void {
    const fw: f32 = @floatFromInt(r.width());
    const fh: f32 = @floatFromInt(r.height());
    var y = r.top;
    while (y < r.bottom) : (y += 1) {
        const row = win.surface.row(y);
        var x = r.left;
        while (x < r.right) : (x += 1) {
            var hits: u32 = 0;
            for (0..4) |j| for (0..4) |i| {
                const px = (@as(f32, @floatFromInt(x - r.left)) + (@as(f32, @floatFromInt(i)) + 0.5) / 4) / fw;
                const py = (@as(f32, @floatFromInt(y - r.top)) + (@as(f32, @floatFromInt(j)) + 0.5) / 4) / fh;
                if (inPolygon(pts, px, py)) hits += 1;
            };
            if (hits == 0) continue;
            const o = &row[@intCast(x)];
            o.* = if (hits == 16) color else gdi.mix(o.*, color, @intCast(hits * 255 / 16));
        }
    }
}

fn inPolygon(pts: []const [2]f32, x: f32, y: f32) bool {
    var in = false;
    var j = pts.len - 1;
    for (pts, 0..) |p, i| {
        const q = pts[j];
        if ((p[1] > y) != (q[1] > y) and x < (q[0] - p[0]) * (y - p[1]) / (q[1] - p[1]) + p[0]) in = !in;
        j = i;
    }
    return in;
}

fn layerRowHeight() i32 {
    return s.px(26);
}

// THE LAYERS' LIST: the top layer first, scrolled to layers_top
var layers_top: usize = 0;

fn layersShown() usize {
    return @intCast(@max(1, @divFloor(layers_r.height(), layerRowHeight())));
}

fn layersBar() ?gdi.scrollbar.Bar {
    const n = doc.layers.items.len;
    const shown = layersShown();
    if (n <= shown) return null;
    return .{ .min = 0, .max = @intCast(n - 1), .page = @intCast(shown), .pos = @intCast(layers_top) };
}

fn layersBarRect() Rect {
    const w = gdi.scrollbar.thickness(s);
    return .{ .left = layers_r.right - w, .top = layers_r.top, .right = layers_r.right, .bottom = layers_r.bottom };
}

// In range, the current layer's row in view
fn layersFollow() void {
    const n = doc.layers.items.len;
    const shown = layersShown();
    const cur_row = n - 1 - @min(doc.current, n - 1);
    if (cur_row < layers_top) layers_top = cur_row;
    if (cur_row >= layers_top + shown) layers_top = cur_row + 1 - shown;
    layers_top = @min(layers_top, n -| shown);
}

// A row of the list (row: from the top layer) where it's drawn
fn layerRow(row: usize) Rect {
    const d: i32 = @as(i32, @intCast(row)) - @as(i32, @intCast(layers_top));
    const w = layers_r.width() - (if (layersBar() != null) gdi.scrollbar.thickness(s) else 0);
    return Rect.xywh(layers_r.left, layers_r.top + d * layerRowHeight(), w, layerRowHeight());
}

fn rowLayer(row: usize) ?usize {
    const n = doc.layers.items.len;
    if (row >= n) return null;
    return n - 1 - row;
}

fn drawPanel(c: *gdi.Canvas) void {
    // the window's own color under the controls (theirs), a line
    // between it and the canvas:
    c.fill(panel_r, t.background);
    c.fill(.{ .left = panel_r.left, .top = panel_r.top, .right = panel_r.left + s.line(1), .bottom = panel_r.bottom }, t.border);
    const f = ui.ui() orelse return;
    // the colors, the secondary under the primary:
    const rad: f32 = @floatFromInt(s.px(2));
    c.fillRound(secondary_r, rad, secondary & 0xFFFFFF);
    c.frameRound(secondary_r, rad, @floatFromInt(s.line(1)), t.border);
    c.fillRound(primary_r, rad, primary & 0xFFFFFF);
    c.frameRound(primary_r, rad, @floatFromInt(s.line(1)), t.border);
    ui.textMid(c, f, swap_r, swap_r.left, "Swap (X)", t.text_dim);
    for (labels[0..label_count]) |lb| ui.textMid(c, f, lb.r, lb.r.left, lb.text, t.text);
    // the layers:
    c.fill(layers_r, t.field);
    var only = gdi.Region.init(a);
    defer only.deinit();
    only.set(layers_r) catch return;
    var lc = gdi.Canvas.init(&win.surface, &only);
    layersFollowKeep();
    var row: usize = layers_top;
    while (rowLayer(row)) |i| : (row += 1) {
        const r = layerRow(row);
        if (r.top >= layers_r.bottom) break;
        const l = doc.layers.items[i];
        if (i == doc.current) lc.fill(r, t.selection);
        const ink = if (i == doc.current) t.selection_text else t.text;
        // the eye: a box, filled when shown:
        const eye = Rect.xywh(r.left + s.px(6), r.top + @divFloor(r.height() - s.px(12), 2), s.px(12), s.px(12));
        if (l.visible) lc.fillRound(eye, rad, ink) else lc.frameRound(eye, rad, @floatFromInt(s.line(1)), ink);
        var b: [96]u8 = undefined;
        const name = std.fmt.bufPrint(&b, "{s}{s}{s}", .{ l.name(), if (l.text != null) "  (text)" else "", if (l.fx.any()) "  fx" else "" }) catch l.name();
        ui.textMid(&lc, f, .{ .left = eye.right + s.px(8), .top = r.top, .right = r.right - s.px(40), .bottom = r.bottom }, eye.right + s.px(8), name, ink);
        var pb: [8]u8 = undefined;
        const pct = std.fmt.bufPrint(&pb, "{d}%", .{@divFloor(@as(u32, l.opacity) * 100 + 127, 255)}) catch "";
        ui.textMid(&lc, f, .{ .left = r.right - s.px(38), .top = r.top, .right = r.right - s.px(4), .bottom = r.bottom }, r.right - s.px(38), pct, if (i == doc.current) ink else t.text_dim);
    }
    if (layersBar()) |b| gdi.scrollbar.draw(&lc, layersBarRect(), true, b, .none, .none, t, s);
    c.frame(layers_r, s.line(1), t.border);
    ui.draw(c);
}

// Scrolled within range (layers deleted since)
fn layersFollowKeep() void {
    layers_top = @min(layers_top, doc.layers.items.len -| layersShown());
}

fn drawStatus(c: *gdi.Canvas) void {
    var b1: [64]u8 = undefined;
    var b2: [48]u8 = undefined;
    var b3: [32]u8 = undefined;
    var b4: [48]u8 = undefined;
    const at = toDoc(mouse[0], mouse[1]);
    const inside = canvas_r.contains(mouse[0], mouse[1]) and at[0] >= 0 and at[1] >= 0 and at[0] < @as(f32, @floatFromInt(doc.width)) and at[1] < @as(f32, @floatFromInt(doc.height));
    const pos = if (inside) std.fmt.bufPrint(&b1, "{d}, {d}", .{ @as(i32, @intFromFloat(at[0])), @as(i32, @intFromFloat(at[1])) }) catch "" else "";
    const size = std.fmt.bufPrint(&b2, "{d} x {d}", .{ doc.width, doc.height }) catch "";
    const zm = std.fmt.bufPrint(&b3, "{d}%", .{@as(i32, @intFromFloat(zoom * 100 + 0.5))}) catch "";
    const hint = if (note_len > 0) note_buf[0..note_len] else if (hist.ok) tool_names[@intFromEnum(tool)] else "History off (disk full)";
    const undo_name = if (hist.canUndo()) std.fmt.bufPrint(&b4, "Undo: {s}", .{hist.undoName()}) catch "" else "";
    ui.statusBar(c, status_r, &.{ .{ .text = hint }, .{ .text = undo_name, .width = 150 }, .{ .text = pos, .width = 90 }, .{ .text = size, .width = 100 }, .{ .text = zm, .width = 60 } });
}

// EVENTS

fn ctrlOf(e: zwin.Event) bool {
    return e.b & (M.left_ctrl | M.right_ctrl) != 0;
}

fn shiftOf(e: zwin.Event) bool {
    return e.b & (M.left_shift | M.right_shift) != 0;
}

fn dispatch(e: zwin.Event) void {
    if (filedialog.owns(e.window)) return filedialog.event(e);
    if (form.owns(e.window)) return form.event(e);
    if (colordialog.owns(e.window)) return colordialog.event(e);
    if (mb.owns(e.window)) {
        mb.popup.event(e);
        return paintBar();
    }
    if (e.window != win.id) return;
    switch (e.kind) {
        K.close => return askQuit(),
        K.size => {
            client.refresh(&win) catch {};
            layout();
            return paintAll();
        },
        K.drag_enter, K.drag_over => {
            const files = e.a >> 8 == zwin.Drop.files;
            client.dragAnswer(win.id, if (files) zwin.Drop.copy else 0);
            return;
        },
        K.drag_leave => return,
        K.drag_drop => return dropped(e),
        K.settings => {
            t = if (e.a != 0) &gdi.light else &gdi.dark;
            s = .{ .dpi = e.b };
            fonts.reset();
            setupMenus();
            layout();
            return paintAll();
        },
        else => {},
    }
    if (mb.event(e) == .redraw) return paintBar();
    if (mb.hasKeys()) return;
    switch (tb.event(e)) {
        .pressed => |i| {
            command(std.meta.intToEnum(Id, i) catch return);
            return paintAll();
        },
        .redraw => return paintAll(),
        else => {},
    }
    switch (e.kind) {
        K.key_down => return key(e),
        K.key_up => {
            if (e.a == 0x39) space_down = false;
            return;
        },
        K.wheel => return wheel(e),
        K.button_down => if (buttonDown(e)) return,
        K.mouse_move => if (mouseMove(e)) return,
        K.button_up => if (buttonUp(e)) return,
        K.mouse_leave => {
            const was = mouse;
            mouse = .{ -1, -1 };
            tipFollow(-1, -1);
            if (brushTool()) paintCanvas(cursorRect(was));
            return;
        },
        else => {},
    }
    // the panel's widgets:
    if (e.kind == K.button_up) {
        panelDone();
        // a slider let go: its number a moment longer:
        if (value_tip) |*v| v.until = @min(v.until, zdos.millis() + 700);
    }
    switch (ui.event(e)) {
        .none, .activate, .header, .enter, .escape => {},
        .redraw => paintPanel(),
        .changed => |i| {
            showValue(i);
            // a tool's setting: the panel alone (the picture as it was):
            if (i != w_lopacity and i != w_blend) return paintPanel();
            if (current()) |l| {
                if (i == w_lopacity) {
                    panelChange(l);
                    l.opacity = @intCast(@divFloor(ui.get(i).pos * 255 + 50, 100));
                    doc.dirtyAll();
                } else if (i == w_blend) {
                    panelChange(l);
                    l.blend = @enumFromInt(@as(u8, @intCast(ui.get(i).sel orelse 0)));
                    doc.dirtyAll();
                    panelDone();
                }
            }
            paintAll();
        },
        .pressed => |i| {
            if (i == w_reset) {
                resetTool();
                note("Tool settings reset");
                return paintPanel();
            }
            for (layer_buttons, 0..) |bi, k| if (bi == i) {
                command(switch (k) {
                    0 => .layer_new,
                    1 => .layer_copy,
                    2 => .layer_delete,
                    3 => .layer_up,
                    4 => .layer_down,
                    else => .layer_merge,
                });
            };
            paintAll();
        },
    }
}

fn key(e: zwin.Event) void {
    const ctrl = ctrlOf(e);
    const shift = shiftOf(e);
    note_len = 0;
    if (ui.focus) |fi| if (ui.get(fi).kind == .field or ui.get(fi).kind == .spin) {
        if (ui.event(e) != .none) paintAll();
        return;
    };
    if (ctrl) {
        const c: ?Id = switch (e.a) {
            0x2C => .undo, // Z
            0x15 => .redo, // Y
            0x2D => .cut, // X
            0x2E => .copy, // C
            0x2F => .paste, // V
            0x1F => .save, // S
            0x18 => .open, // O
            0x31 => if (shift) .layer_new else .new, // N
            0x1E => .select_all, // A
            0x20 => .deselect, // D
            0x0D, 0x4E => .zoom_in, // =, keypad +
            0x0C, 0x4A => .zoom_out, // -, keypad -
            0x0B => .zoom_fit, // 0
            0x02 => .zoom_actual, // 1
            else => null,
        };
        if (c) |cmd| {
            command(cmd);
            return paintAll();
        }
        return;
    }
    const next: ?Tool = switch (e.a) {
        0x2F => .move, // V
        0x32 => if (tool == .select_rect) .select_ellipse else .select_rect, // M
        0x19 => .pencil, // P
        0x30 => .brush, // B
        0x1E => .airbrush, // A
        0x12 => .eraser, // E
        0x22 => if (tool == .fill) .gradient else .fill, // G
        0x1F => .smudge, // S
        0x17 => .picker, // I
        0x26 => .line, // L
        0x13 => .rect, // R
        0x18 => .ellipse, // O
        0x14 => .text, // T
        else => null,
    };
    if (next) |tl| {
        tool = tl;
        return paintAll();
    }
    switch (e.a) {
        0x2D => std.mem.swap(u32, &primary, &secondary), // X
        0x20 => { // D: black and white
            primary = 0xFF000000;
            secondary = 0xFFFFFFFF;
        },
        0x1A => ui.get(w_size).pos = @max(1, ui.get(w_size).pos - @max(1, @divFloor(ui.get(w_size).pos, 5))), // [
        0x1B => ui.get(w_size).pos = @min(200, ui.get(w_size).pos + @max(1, @divFloor(ui.get(w_size).pos, 5))), // ]
        0xE053 => command(.clear), // Delete
        0x01 => { // Esc: the drag thrown away, else the selection
            switch (drag) {
                .stroke => |*d| d.s.cancel(),
                .smudge => |*m| m.cancel(),
                .gradient => {},
                else => doc.selection = null,
            }
            drag = .none;
        },
        0x39 => space_down = true,
        else => return,
    }
    paintAll();
}

fn wheel(e: zwin.Event) void {
    // the layers' list scrolled:
    if (layers_r.contains(e.x, e.y)) {
        const d: i32 = @bitCast(e.a);
        if (d > 0) layers_top -|= 1 else layers_top += 1;
        layers_top = @min(layers_top, doc.layers.items.len -| layersShown());
        return paintAll();
    }
    if (!canvas_r.contains(e.x, e.y)) {
        _ = ui.event(e);
        return paintAll();
    }
    const d: i32 = @bitCast(e.a);
    if (ctrlOf(e)) {
        zoomStep(if (d > 0) 1 else -1, e.x, e.y);
    } else {
        const step = @as(f32, @floatFromInt(s.px(60))) / zoom * @as(f32, @floatFromInt(-d));
        if (shiftOf(e)) vx += step else vy += step;
        clampView();
    }
    paintAll();
}

fn cursorRect(at: [2]i32) Rect {
    const r: i32 = @intFromFloat(brushRadius() * zoom + 3);
    return Rect.xywh(at[0] - r, at[1] - r, 2 * r + 1, 2 * r + 1);
}

// The stroke's color: the primary with the left button, the
// secondary with the right
var stroke_button: u32 = 1;

fn buttonDown(e: zwin.Event) bool {
    note_len = 0;
    mouse = .{ e.x, e.y };
    // the colors:
    if (e.a == 1 and primary_r.contains(e.x, e.y)) {
        pickColor(&primary);
        return true;
    }
    if (e.a == 1 and secondary_r.contains(e.x, e.y)) {
        pickColor(&secondary);
        return true;
    }
    if (e.a == 1 and swap_r.contains(e.x, e.y)) {
        std.mem.swap(u32, &primary, &secondary);
        paintAll();
        return true;
    }
    // the tools:
    if (tools_r.contains(e.x, e.y)) {
        for (0..tool_names.len) |i| if (toolRect(i).contains(e.x, e.y)) {
            tool = @enumFromInt(i);
            note(tool_names[i]);
            tip_shown = false;
            tip_quiet = true;
            paintAll();
            return true;
        };
        return true;
    }
    // the layers' list: the eye, else the layer chosen (twice: its
    // properties):
    if (layers_r.contains(e.x, e.y)) {
        // its scroll bar:
        if (layersBar()) |b| if (layersBarRect().contains(e.x, e.y)) {
            const n = doc.layers.items.len;
            const shown = layersShown();
            switch (gdi.scrollbar.hit(layersBarRect(), true, b, s, e.x, e.y)) {
                .up => layers_top -|= 1,
                .down => layers_top += 1,
                .page_up => layers_top -|= shown,
                .page_down => layers_top += shown,
                else => {},
            }
            layers_top = @min(layers_top, n -| shown);
            paintAll();
            return true;
        };
        const row: usize = layers_top + @as(usize, @intCast(@divFloor(e.y - layers_r.top, layerRowHeight())));
        const i = rowLayer(row) orelse return true;
        const l = doc.layers.items[i];
        if (e.x < layers_r.left + s.px(24)) {
            propsStep(if (l.visible) "Hide layer" else "Show layer", l, struct {
                fn f(x: *image.Layer) void {
                    x.visible = !x.visible;
                }
            }.f);
        } else {
            const again = doc.current == i and zdos.millis() -% last_click < 400;
            doc.current = i;
            syncPanel();
            last_click = zdos.millis();
            if (again) {
                if (l.text != null) textDialog(null) else propsDialog();
            }
        }
        paintAll();
        return true;
    }
    // the scroll bars:
    for ([_]bool{ false, true }) |vertical| {
        const r = if (vertical) vbar_r else hbar_r;
        if (!r.contains(e.x, e.y)) continue;
        const b = if (vertical) vbar() else hbar();
        const page = @as(f32, @floatFromInt(if (vertical) canvas_r.height() else canvas_r.width())) / zoom;
        const v = if (vertical) &vy else &vx;
        switch (gdi.scrollbar.hit(r, vertical, b, s, e.x, e.y)) {
            .up => v.* -= 40 / zoom,
            .down => v.* += 40 / zoom,
            .page_up => v.* -= page,
            .page_down => v.* += page,
            .thumb => {
                const g = gdi.scrollbar.geo(r, vertical, b, s);
                drag = if (vertical) .{ .vthumb = e.y - g.thumb.top } else .{ .hthumb = e.x - g.thumb.left };
            },
            .none => {},
        }
        clampView();
        paintAll();
        return true;
    }
    if (!canvas_r.contains(e.x, e.y)) return false;
    // panning: the middle button, or Space held:
    if (e.a == 4 or (e.a == 1 and space_down)) {
        drag = .{ .pan = .{ .x = e.x, .y = e.y, .vx = vx, .vy = vy } };
        return true;
    }
    if (e.a != 1 and e.a != 2) return true;
    startTool(e);
    return true;
}

var last_click: u64 = 0;

fn startTool(e: zwin.Event) void {
    const p = toDoc(e.x, e.y);
    const l = current() orelse return;
    stroke_button = e.a;
    const color = if (e.a == 2) secondary else primary;
    const op: u8 = @intCast(@divFloor(ui.get(w_opacity).pos * 255 + 50, 100));
    const paints = switch (tool) {
        .pencil, .brush, .airbrush, .eraser, .smudge, .line, .rect, .ellipse, .fill, .gradient => true,
        else => false,
    };
    if (paints and l.text != null) return note("A text layer: Text to pixels first, or a new layer");
    switch (tool) {
        .picker => {
            const c = doc.pixel(@intFromFloat(@floor(p[0])), @intFromFloat(@floor(p[1])));
            if (c >> 24 != 0) {
                if (e.a == 2) secondary = c | 0xFF000000 else primary = c | 0xFF000000;
            }
            paintAll();
        },
        .fill => {
            paint.fill(a, doc, l, &hist, @intFromFloat(@floor(p[0])), @intFromFloat(@floor(p[1])), color, op, @intCast(ui.get(w_tol).pos), ui.get(w_contig).checked) catch note("Not enough memory");
            changed();
            paintAll();
        },
        .gradient => {
            const c0 = if (e.a == 2) secondary else primary;
            const c1 = if (e.a == 2) primary else secondary;
            drag = .{ .gradient = .{ .x0 = p[0], .y0 = p[1], .x1 = p[0], .y1 = p[1], .c0 = c0, .c1 = c1 } };
        },
        .smudge => {
            drag = .{ .smudge = paint.Smudge.begin(a, doc, l, &hist, brushRadius(), @as(f32, @floatFromInt(ui.get(w_opacity).pos)) / 100, hardness()) catch return note("Not enough memory") };
            drag.smudge.to(p[0], p[1]);
        },
        // on a text layer's words: those edited; elsewhere a new one:
        .text => {
            const x: i32 = @intFromFloat(@floor(p[0]));
            const y: i32 = @intFromFloat(@floor(p[1]));
            if (textLayerAt(x, y)) |i| {
                doc.current = i;
                syncPanel();
                textDialog(null);
                paintAll();
            } else textDialog(.{ x, y });
        },
        .move => drag = .{ .move = .{ .m = paint.Move.begin(a, doc, l, &hist) catch return note("Not enough memory"), .x0 = @intFromFloat(@floor(p[0])), .y0 = @intFromFloat(@floor(p[1])) } },
        .select_rect, .select_ellipse => {
            drag = .{ .select = .{ .kind = if (tool == .select_rect) .rect else .ellipse, .x0 = @round(p[0]), .y0 = @round(p[1]) } };
            doc.selection = null;
        },
        .pencil, .brush, .airbrush, .eraser => {
            const names = [_][]const u8{ "Pencil", "Brush", "Airbrush", "Eraser" };
            const k = @intFromEnum(tool) - @intFromEnum(Tool.pencil);
            var st = paint.Stroke.begin(a, doc, l, &hist, names[k], color, op);
            st.erase = tool == .eraser;
            if (tool == .airbrush) st.rng = std.Random.DefaultPrng.init(zdos.millis());
            drag = .{ .stroke = .{ .s = st, .shape = null, .x0 = p[0], .y0 = p[1] } };
            strokeTo(p);
        },
        .line, .rect, .ellipse => {
            const names = [_][]const u8{ "Line", "Rectangle", "Ellipse" };
            const k = @intFromEnum(tool) - @intFromEnum(Tool.line);
            const st = paint.Stroke.begin(a, doc, l, &hist, names[k], color, op);
            drag = .{ .stroke = .{ .s = st, .shape = @enumFromInt(k), .x0 = p[0], .y0 = p[1] } };
        },
    }
}

fn hardness() f32 {
    return @as(f32, @floatFromInt(ui.get(w_hard).pos)) / 100;
}

// The stroke on to p, the changed part shown
fn strokeTo(p: [2]f32) void {
    const d = &drag.stroke;
    const r = brushRadius();
    const from = d.s.last orelse p;
    if (tool == .airbrush) {
        // the first puff where it starts, then along the path:
        if (d.s.last == null) d.s.spray(p[0], p[1], r, hardness(), paint.Stroke.puffDots(r));
        d.s.sprayTo(p[0], p[1], r, hardness());
    } else d.s.to(p[0], p[1], r, hardness(), tool == .pencil);
    d.s.apply();
    paintCanvas(toScreen(@min(from[0], p[0]) - r - 2, @min(from[1], p[1]) - r - 2, @max(from[0], p[0]) + r + 2, @max(from[1], p[1]) + r + 2).hull(cursorRect(mouse)));
}

// The airbrush sprays while held still
fn airbrushTick(now: u64) void {
    if (drag != .stroke or tool != .airbrush or drag.stroke.shape != null) return;
    if (now -% last_airbrush < 50) return;
    last_airbrush = now;
    const d = &drag.stroke;
    const at = d.s.last orelse return;
    // held still: a smaller puff each tick, filling in slowly:
    d.s.spray(at[0], at[1], brushRadius(), hardness(), @max(1, paint.Stroke.puffDots(brushRadius()) / 3));
    d.s.apply();
    const r = brushRadius() + 2;
    paintCanvas(toScreen(at[0] - r, at[1] - r, at[0] + r, at[1] + r));
}

fn mouseMove(e: zwin.Event) bool {
    const was = mouse;
    mouse = .{ e.x, e.y };
    if (drag == .none) tipFollow(e.x, e.y);
    switch (drag) {
        .none => {
            if (brushTool() and (canvas_r.contains(e.x, e.y) or canvas_r.contains(was[0], was[1]))) {
                paintCanvas(cursorRect(was).hull(cursorRect(mouse)));
                return true;
            }
            if (canvas_r.contains(e.x, e.y)) {
                var c = gdi.Canvas.init(&win.surface, null);
                drawStatus(&c);
                client.present(&win, status_r) catch {};
            }
            return false;
        },
        .stroke => |*d| {
            const p = toDoc(e.x, e.y);
            if (d.shape) |sh| {
                var x1 = p[0];
                var y1 = p[1];
                // Shift: square, circle, or 45 degrees:
                if (shiftOf(e)) {
                    const dx = x1 - d.x0;
                    const dy = y1 - d.y0;
                    if (sh == .line) {
                        const ang = @round(std.math.atan2(dy, dx) / (std.math.pi / 4.0)) * (std.math.pi / 4.0);
                        const len = @sqrt(dx * dx + dy * dy);
                        x1 = d.x0 + @cos(ang) * len;
                        y1 = d.y0 + @sin(ang) * len;
                    } else {
                        const m = @max(@abs(dx), @abs(dy));
                        x1 = d.x0 + std.math.copysign(m, dx);
                        y1 = d.y0 + std.math.copysign(m, dy);
                    }
                }
                d.s.shape(sh, d.x0, d.y0, x1, y1, @floatFromInt(ui.get(w_size).pos), ui.get(w_filled).checked, @as(f32, @floatFromInt(ui.get(w_hard).pos)) / 100);
                d.s.apply();
                paintCanvas(canvas_r);
            } else strokeTo(p);
            return true;
        },
        .smudge => |*m| {
            const p = toDoc(e.x, e.y);
            const from = m.last orelse p;
            m.to(p[0], p[1]);
            const r = brushRadius();
            paintCanvas(toScreen(@min(from[0], p[0]) - r - 2, @min(from[1], p[1]) - r - 2, @max(from[0], p[0]) + r + 2, @max(from[1], p[1]) + r + 2).hull(cursorRect(was)).hull(cursorRect(mouse)));
            return true;
        },
        .gradient => |*g| {
            const p = toDoc(e.x, e.y);
            g.x1 = p[0];
            g.y1 = p[1];
            paintCanvas(canvas_r);
            return true;
        },
        .move => |*d| {
            const p = toDoc(e.x, e.y);
            d.dx = @as(i32, @intFromFloat(@floor(p[0]))) - d.x0;
            d.dy = @as(i32, @intFromFloat(@floor(p[1]))) - d.y0;
            d.m.to(d.dx, d.dy);
            layer_box = layerBox();
            paintCanvas(canvas_r);
            return true;
        },
        .select => |d| {
            const p = toDoc(e.x, e.y);
            const x0: i32 = @intFromFloat(@min(d.x0, @round(p[0])));
            const y0: i32 = @intFromFloat(@min(d.y0, @round(p[1])));
            const x1: i32 = @intFromFloat(@max(d.x0, @round(p[0])));
            const y1: i32 = @intFromFloat(@max(d.y0, @round(p[1])));
            doc.selection = if (x1 > x0 and y1 > y0) .{ .kind = d.kind, .x0 = @max(0, x0), .y0 = @max(0, y0), .x1 = @min(doc.width, x1), .y1 = @min(doc.height, y1) } else null;
            paintCanvas(canvas_r);
            return true;
        },
        .pan => |d| {
            vx = d.vx - @as(f32, @floatFromInt(e.x - d.x)) / zoom;
            vy = d.vy - @as(f32, @floatFromInt(e.y - d.y)) / zoom;
            clampView();
            paintAll();
            return true;
        },
        .hthumb, .vthumb => {
            const vertical = drag == .vthumb;
            const grab = if (vertical) drag.vthumb else drag.hthumb;
            const r = if (vertical) vbar_r else hbar_r;
            const b = if (vertical) vbar() else hbar();
            const g = gdi.scrollbar.geo(r, vertical, b, s);
            const pos = gdi.scrollbar.posAt(r, vertical, b, s, (if (vertical) e.y - g.track.top else e.x - g.track.left) - grab);
            if (vertical) vy = @as(f32, @floatFromInt(pos)) / zoom else vx = @as(f32, @floatFromInt(pos)) / zoom;
            clampView();
            paintAll();
            return true;
        },
    }
}

fn buttonUp(e: zwin.Event) bool {
    _ = e;
    switch (drag) {
        .none => return false,
        .stroke => |*d| {
            d.s.finish();
            changed();
        },
        .move => |*d| {
            // a text layer's words moved with its pixels:
            const l = d.m.layer;
            if (l.text) |*tx| {
                const was = history.Props.of(l);
                tx.x += d.dx;
                tx.y += d.dy;
                hist.propsChanged(l.id, was, history.Props.of(l));
            }
            d.m.finish();
            changed();
        },
        .smudge => |*m| {
            m.finish();
            changed();
        },
        .gradient => |g| {
            drag = .none;
            const l = current() orelse return true;
            const op: u8 = @intCast(@divFloor(ui.get(w_opacity).pos * 255 + 50, 100));
            if (g.x1 != g.x0 or g.y1 != g.y0) {
                paint.gradient(doc, l, &hist, if (ui.get(w_radial).checked) .radial else .linear, g.x0, g.y0, g.x1, g.y1, g.c0, g.c1, op) catch note("Not enough memory");
                changed();
            }
        },
        else => {},
    }
    drag = .none;
    paintAll();
    return true;
}
